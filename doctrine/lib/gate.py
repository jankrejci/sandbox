"""Run every check of a project in one run that can be watched.

A run evaluates the flake once into a plan, gives every check that is
not in the store to one `nix build --keep-going`, then runs the steps
that are not builds. It prints what ends as it ends, and keeps the
result in the git directory of the worktree for `status` and `log`.

Exit: 0 passed, 1 failed or stopped, 2 refused, stale or nothing to
show, 3 still running.
"""

import argparse
import collections
import concurrent.futures
import contextlib
import dataclasses
import enum
import fcntl
import hashlib
import json
import os
import pathlib
import queue
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
from collections.abc import Iterator, Mapping, Sequence
from typing import IO, NoReturn, Self

# A run that prints nothing for this long says what it waits for, so
# that a slow run cannot be taken for a hung one.
QUIET_SECONDS = 20.0
STEP_POLL_SECONDS = 0.1
ERROR_LINES = 12
SHOWN_BUILDS = 4
CLAIM_WAIT_SECONDS = 0.2

# The activity numbers of nix's internal-json log format.
BUILDS_ACTIVITY = 104
BUILD_ACTIVITY = 105
FETCH_ACTIVITY = 108
PROGRESS_RESULT = 105
EVENT_PREFIX = "@nix "
ERROR_LEVEL = 0
STORE_HASH_LENGTH = 32
# nix colours its messages, and a log is read without a terminal.
COLOUR = re.compile(r"\x1b\[[0-9;]*m")

# Set inside the dev shell, so that the gate enters it once.
DEV_SHELL_MARK = "GATE_DEV_SHELL"

FLAKE_EVAL = "flake-eval"
COMMIT_MESSAGES = "commit-messages"
OWN_STEPS = (FLAKE_EVAL, COMMIT_MESSAGES)
# A step name is a file name in the state of a run.
STEP_NAME = re.compile(r"[A-Za-z0-9._-]+")

# A `run.json` of another layout reads as no run.
RUN_VERSION = 1

PLAN_EXPRESSION = """
checks: builtins.mapAttrs (_: check: {
  drv = builtins.unsafeDiscardStringContext check.drvPath;
  out = builtins.unsafeDiscardStringContext check.outPath;
}) checks
"""


class ExitCode(enum.IntEnum):
    PASSED = 0
    FAILED = 1
    REFUSED = 2
    RUNNING = 3


class State(enum.StrEnum):
    QUEUED = "queued"
    RUNNING = "running"
    BUILDING = "building"
    CACHED = "cached"
    BUILT = "built"
    PASSED = "passed"
    FAILED = "failed"
    STOPPED = "stopped"


def shown(state: State) -> str:
    """Spell a state for a reader, with a failure in capitals."""
    return state.value.upper() if state is State.FAILED else state.value


OPEN_STATES = frozenset({State.QUEUED, State.RUNNING, State.BUILDING})
# A check has a row of its own only while it needs a reader's eye.
SHOWN_CHECK_STATES = frozenset({State.BUILDING, State.FAILED, State.STOPPED})
CHECK_COUNTS = (
    (State.CACHED, "cached"),
    (State.BUILT, "built"),
    (State.BUILDING, "building"),
    (State.QUEUED, "queued"),
    (State.FAILED, "failed"),
)
# The states a run says aloud, and the state each is said as.
ANNOUNCED = {
    State.RUNNING: State.RUNNING,
    State.PASSED: State.PASSED,
    State.BUILT: State.PASSED,
    State.FAILED: State.FAILED,
}


class RefusalError(Exception):
    """The gate cannot start, and the message says what clears it."""


class PlanError(Exception):
    """The flake did not evaluate into its checks."""


@dataclasses.dataclass
class Item:
    """One row of a run: a step, or a check of the flake."""

    name: str
    state: State


@dataclasses.dataclass
class Check(Item):
    """The row of a flake check, with what nix builds for it."""

    drv: str
    out: str


def item_of(entry: Mapping[str, str]) -> Item:
    state = State(entry["state"])
    if "drv" in entry:
        return Check(entry["name"], state, entry["drv"], entry["out"])
    return Item(entry["name"], state)


@dataclasses.dataclass
class Run:
    title: list[str]
    tree: str
    started: float
    items: list[Item]
    ended: float | None = None
    refused: str | None = None
    version: int = RUN_VERSION

    def to_json(self) -> str:
        return json.dumps(dataclasses.asdict(self), indent=1)

    @classmethod
    def from_json(cls, text: str) -> Self:
        data = json.loads(text)
        if data["version"] != RUN_VERSION:
            raise ValueError(f"Not a run of this gate: {data['version']=}")
        return cls(
            title=data["title"],
            tree=data["tree"],
            started=data["started"],
            items=[item_of(entry) for entry in data["items"]],
            ended=data["ended"],
            refused=data["refused"],
        )


@dataclasses.dataclass(frozen=True)
class Step:
    name: str
    program: pathlib.Path


@dataclasses.dataclass(frozen=True)
class Config:
    system: str
    gitlint: pathlib.Path
    steps: list[Step]
    nix_arguments: list[str]


@dataclasses.dataclass(frozen=True)
class ErrorMessage:
    text: str


@dataclasses.dataclass(frozen=True)
class BuildStarted:
    activity: int
    drv: str


@dataclasses.dataclass(frozen=True)
class FetchStarted:
    activity: int


@dataclasses.dataclass(frozen=True)
class CountStarted:
    """The start of the activity whose progress counts the builds."""

    activity: int


@dataclasses.dataclass(frozen=True)
class Progress:
    activity: int
    expected: int


@dataclasses.dataclass(frozen=True)
class Stopped:
    activity: int


# The lines of nix's log that the gate acts on.
Event = (
    ErrorMessage
    | BuildStarted
    | FetchStarted
    | CountStarted
    | Progress
    | Stopped
)


@dataclasses.dataclass(frozen=True)
class OpenBuild:
    drv: str
    began: float


@dataclasses.dataclass(frozen=True)
class Verdict:
    line: str
    code: ExitCode


class Store:
    """The newest run of a worktree, kept in its git directory.

    Only the process that holds the lock writes here, so a reader
    never sees a half-written run.
    """

    def __init__(self, directory: pathlib.Path) -> None:
        self.directory = directory
        self.lock_file = directory / "lock"
        self.run_file = directory / "run.json"
        self.errors_file = directory / "errors.log"
        self.log_directory = directory / "log"

    def log_file(self, step: str) -> pathlib.Path:
        return self.log_directory / f"{step}.log"

    def holder_alive(self) -> bool:
        try:
            with self.lock_file.open() as lock:
                fcntl.flock(lock, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except FileNotFoundError:
            return False
        except BlockingIOError:
            return True
        return False

    @contextlib.contextmanager
    def claim(self) -> Iterator[None]:
        """Hold the run for this process until the block ends.

        The kernel gives the lock to one process and takes it back when
        that process dies, so two starts cannot both hold it and a
        killed run leaves no claim behind.
        """
        self.directory.mkdir(parents=True, exist_ok=True)
        with self.lock_file.open("a") as lock:
            for last in (False, True):
                try:
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError:
                    if last:
                        raise RefusalError(
                            "a run is in progress;"
                            " read it with `nix run .#gate -- status`"
                        ) from None
                    # A `status` holds the lock while it looks.
                    time.sleep(CLAIM_WAIT_SECONDS)
                else:
                    break
            yield

    def clear(self) -> None:
        for entry in self.directory.iterdir():
            if entry == self.lock_file:
                continue
            if entry.is_dir():
                shutil.rmtree(entry)
            else:
                entry.unlink()
        self.log_directory.mkdir()

    def save(self, run: Run) -> None:
        partial = self.run_file.with_suffix(".tmp")
        partial.write_text(run.to_json())
        partial.replace(self.run_file)

    def load(self) -> Run | None:
        try:
            run = Run.from_json(self.run_file.read_text())
        except (FileNotFoundError, KeyError, ValueError):
            return None
        if not self.holder_alive():
            for item in run.items:
                if item.state in OPEN_STATES:
                    item.state = State.STOPPED
        return run


def run_git(*arguments: str) -> str:
    result = subprocess.run(
        ["git", *arguments],
        check=True,
        capture_output=True,
        text=True,
        errors="replace",
    )
    return result.stdout


def untracked_files() -> list[str]:
    listing = run_git("ls-files", "--others", "--exclude-standard", "-z")
    return [name for name in listing.split("\0") if name]


def fingerprint() -> str:
    """Hash the commit, the changes on top of it and the untracked files."""
    digest = hashlib.sha256()
    for arguments in (
        ("rev-parse", "HEAD"),
        ("status", "--porcelain"),
        ("diff", "HEAD"),
    ):
        digest.update(run_git(*arguments).encode())
    for name in untracked_files():
        path = pathlib.Path(name)
        if path.is_file():
            # A file can be larger than memory, so it is hashed in parts.
            with path.open("rb") as file:
                digest.update(hashlib.file_digest(file, "sha256").digest())
    return digest.hexdigest()


def describe_tree() -> list[str]:
    """Say what tree a run tests, and what of it a flake cannot see."""
    commit = run_git("rev-parse", "--short=12", "HEAD").strip()
    if not run_git("status", "--porcelain"):
        return [f"gate: commit {commit}"]
    lines = [f"gate: commit {commit} with uncommitted changes"]
    untracked = untracked_files()
    if untracked:
        lines.append(
            f"gate: untracked, not seen by the flake: {' '.join(untracked)}"
        )
    return lines


def plan_command(system: str, nix_arguments: Sequence[str]) -> list[str]:
    return [
        "nix",
        "eval",
        *nix_arguments,
        "--json",
        f".#checks.{system}",
        "--apply",
        PLAN_EXPRESSION,
    ]


def parse_plan(text: str) -> list[Check]:
    plan = json.loads(text)
    return [
        Check(name, State.QUEUED, entry["drv"], entry["out"])
        for name, entry in sorted(plan.items())
    ]


def label(drv: str) -> str:
    """Name a derivation without its store directory and its hash."""
    name = pathlib.PurePath(drv).name.removesuffix(".drv")
    return (
        name[STORE_HASH_LENGTH + 1 :] if len(name) > STORE_HASH_LENGTH else name
    )


def parse_event(line: str) -> Event | None:
    if not line.startswith(EVENT_PREFIX):
        return None
    try:
        return event_of(json.loads(line.removeprefix(EVENT_PREFIX)))
    except json.JSONDecodeError:
        return None


def event_of(data: object) -> Event | None:
    """Read the events the gate acts on, and drop every other one."""
    match data:
        case {"action": "msg", "level": level, "msg": str(message)}:
            if level == ERROR_LEVEL:
                return ErrorMessage(COLOUR.sub("", message))
        case {"action": "start", "id": int(activity), "type": kind, **rest}:
            return start_of(activity, kind, rest.get("fields"))
        case {"action": "stop", "id": int(activity)}:
            return Stopped(activity)
        case {
            "action": "result",
            "id": int(activity),
            "type": kind,
            "fields": [int(), int(expected), *_],
        } if kind == PROGRESS_RESULT:
            return Progress(activity, expected)
    return None


def start_of(activity: int, kind: object, fields: object) -> Event | None:
    match fields:
        case [str(drv), *_] if kind == BUILD_ACTIVITY:
            return BuildStarted(activity, drv)
    if kind == FETCH_ACTIVITY:
        return FetchStarted(activity)
    if kind == BUILDS_ACTIVITY:
        return CountStarted(activity)
    return None


def read_events(stream: IO[str], events: queue.Queue[Event | None]) -> None:
    """Pass the events of a build on, and `None` when the build is over."""
    for line in stream:
        event = parse_event(line)
        if event is not None:
            events.put(event)
    events.put(None)


@contextlib.contextmanager
def child(
    command: Sequence[str], stdout: IO[str] | int, stderr: IO[str] | int
) -> Iterator[subprocess.Popen[str]]:
    """Start a process that does not outlive the block."""
    process = subprocess.Popen(
        command,
        stdin=subprocess.DEVNULL,
        stdout=stdout,
        stderr=stderr,
        text=True,
        errors="replace",
    )
    try:
        yield process
    finally:
        if process.poll() is None:
            process.terminate()
        process.wait()


def table(run: Run) -> list[str]:
    """List the checks that build or failed, every step, and the counts."""
    lines = [
        f"  {shown(item.state):<8} {item.name}"
        for item in run.items
        if not isinstance(item, Check) or item.state in SHOWN_CHECK_STATES
    ]
    checks = [item for item in run.items if isinstance(item, Check)]
    if checks:
        counts = collections.Counter(item.state for item in checks)
        lines.append(
            "checks: "
            + ", ".join(
                f"{counts[state]} {word}" for state, word in CHECK_COUNTS
            )
        )
    return lines


def verdict(run: Run) -> Verdict:
    if run.refused is not None:
        return Verdict(f"gate: REFUSED: {run.refused}", ExitCode.REFUSED)
    total = len(run.items)
    seconds = int((run.ended or time.time()) - run.started)
    states = collections.Counter(item.state for item in run.items)
    still_open = sum(states[state] for state in OPEN_STATES)
    if still_open:
        done = total - still_open
        return Verdict(
            f"gate: RUNNING: {done} of {total} done after {seconds} s",
            ExitCode.RUNNING,
        )
    failed = states[State.FAILED]
    if failed:
        return Verdict(
            f"gate: FAILED: {failed} of {total} failed in {seconds} s;"
            " read one with `nix run .#gate -- log <name>`",
            ExitCode.FAILED,
        )
    if states[State.STOPPED] or not total:
        return Verdict(
            "gate: STOPPED before the end; run the gate again", ExitCode.FAILED
        )
    return Verdict(
        f"gate: PASSED: {total} of {total} in {seconds} s", ExitCode.PASSED
    )


class Console:
    """The lines a run prints, each with the time since the run began."""

    def __init__(self) -> None:
        self.began = time.monotonic()
        self.last_said = self.began

    def say(self, text: str) -> None:
        elapsed = int(time.monotonic() - self.began)
        print(f"[{elapsed // 60}:{elapsed % 60:02d}] {text}", flush=True)
        self.last_said = time.monotonic()

    def quiet(self) -> bool:
        return time.monotonic() - self.last_said >= QUIET_SECONDS


class Builds:
    """What nix's log says of one `nix build` up to now."""

    def __init__(self) -> None:
        self.open: dict[int, OpenBuild] = {}
        self.fetches: set[int] = set()
        self.counter: int | None = None
        self.expected = 0
        self.done = 0

    def observe(self, event: Event) -> OpenBuild | None:
        """Take one event in, and return the build that it ended."""
        match event:
            case BuildStarted(activity, drv):
                self.open[activity] = OpenBuild(drv, time.monotonic())
            case FetchStarted(activity):
                self.fetches.add(activity)
            case CountStarted(activity):
                self.counter = activity
            case Progress(activity, expected):
                if activity == self.counter:
                    self.expected = expected
            case Stopped(activity):
                self.fetches.discard(activity)
                build = self.open.pop(activity, None)
                if build is not None:
                    self.done += 1
                return build
        return None

    def waiting(self) -> str:
        """Say what the build waits for now."""
        names = [label(build.drv) for build in self.open.values()]
        if not names:
            return f"waiting: nix, {len(self.fetches)} downloads open"
        hidden = len(names) - SHOWN_BUILDS
        more = f" and {hidden} more" if hidden > 0 else ""
        return f"building {', '.join(names[:SHOWN_BUILDS])}{more}"


class Runner:
    """One run of the gate, from the claim to the verdict."""

    def __init__(self, config: Config, store: Store) -> None:
        self.config = config
        self.store = store
        self.console = Console()
        self.builds = Builds()
        self.checks_of: dict[str, list[Check]] = {}
        steps = [
            FLAKE_EVAL,
            COMMIT_MESSAGES,
            *(step.name for step in config.steps),
        ]
        self.run = Run(
            title=describe_tree(),
            tree=fingerprint(),
            started=time.time(),
            items=[Item(name, State.QUEUED) for name in steps],
        )

    def item(self, name: str) -> Item:
        return next(item for item in self.run.items if item.name == name)

    def record(self, item: Item, state: State) -> None:
        """Give an item its state, keep the run and say what a reader needs."""
        item.state = state
        self.store.save(self.run)
        said = ANNOUNCED.get(state)
        if said is not None:
            self.console.say(f"{shown(said):<7} {item.name}")

    def say_error(self, text: str) -> None:
        with self.store.errors_file.open("a") as file:
            file.write(text.rstrip() + "\n")
        self.console.say("error:")
        for line in text.splitlines()[:ERROR_LINES]:
            print(f"    {line}", flush=True)

    def execute(self) -> ExitCode:
        self.store.save(self.run)
        print("\n".join(self.run.title), flush=True)
        try:
            self.evaluate_and_build()
        except RefusalError as refusal:
            self.run.refused = str(refusal)
        else:
            self.run_step(COMMIT_MESSAGES, self.config.gitlint)
            for step in self.config.steps:
                self.run_step(step.name, step.program)
        self.run.ended = time.time()
        self.store.save(self.run)
        result = verdict(self.run)
        print("\n" + "\n".join([*table(self.run), result.line]), flush=True)
        return result.code

    def evaluate_and_build(self) -> None:
        flake_eval = self.item(FLAKE_EVAL)
        log = self.store.log_file(FLAKE_EVAL)
        self.record(flake_eval, State.RUNNING)
        try:
            checks = self.plan(log)
        except PlanError:
            self.record(flake_eval, State.FAILED)
            self.say_error(log.read_text())
            return
        self.admit(checks)
        self.console.say(f"evaluated {len(checks)} checks")
        # Every other output is evaluated beside the build, so that the
        # second evaluation costs no time of its own.
        with (
            log.open("a") as output,
            child(
                [
                    "nix",
                    "flake",
                    "check",
                    "--no-build",
                    *self.config.nix_arguments,
                ],
                stdout=output,
                stderr=subprocess.STDOUT,
            ) as outputs,
        ):
            self.build(checks)
            while outputs.poll() is None:
                self.heartbeat("evaluating the other outputs of the flake")
                time.sleep(0.1)
            state = State.PASSED if outputs.returncode == 0 else State.FAILED
            self.record(flake_eval, state)

    def plan(self, log: pathlib.Path) -> list[Check]:
        """Evaluate the flake once into its checks."""
        command = plan_command(self.config.system, self.config.nix_arguments)
        with (
            log.open("w") as errors,
            child(command, stdout=subprocess.PIPE, stderr=errors) as process,
        ):
            while True:
                try:
                    output, _ = process.communicate(timeout=1.0)
                except subprocess.TimeoutExpired:
                    self.heartbeat("evaluating the checks of the flake")
                else:
                    break
        if process.returncode != 0:
            raise PlanError(f"nix eval ended with {process.returncode}")
        return parse_plan(output)

    def admit(self, checks: list[Check]) -> None:
        """Take the checks into the run, or refuse a plan that cannot run."""
        if not checks:
            raise RefusalError(
                f"the flake has no checks for {self.config.system};"
                " add them to its `checks` output"
            )
        steps = {item.name for item in self.run.items}
        for check in checks:
            if check.name in steps:
                raise RefusalError(
                    f"the check '{check.name}' has the name of a step;"
                    " rename the step in `gate.steps`"
                )
        self.run.items[1:1] = checks
        self.store.save(self.run)

    def build(self, checks: list[Check]) -> None:
        """Build every check that is not in the store, in one nix build."""
        pending = []
        # One query per check, at once: a query is slow and there are many.
        with concurrent.futures.ThreadPoolExecutor() as pool:
            present = list(pool.map(self.in_store, checks))
        for check, exists in zip(checks, present, strict=True):
            if exists:
                self.record(check, State.CACHED)
            else:
                pending.append(check)
                self.checks_of.setdefault(check.drv, []).append(check)
        cached = len(checks) - len(pending)
        self.console.say(
            f"{cached} of {len(checks)} checks are already in the store"
        )
        if not pending:
            return
        self.console.say(f"building {len(pending)} checks")
        command = [
            "nix",
            "build",
            *self.config.nix_arguments,
            "--keep-going",
            "--no-link",
            "--log-format",
            "internal-json",
            *(f"{check.drv}^*" for check in pending),
        ]
        events: queue.Queue[Event | None] = queue.Queue()
        with child(
            command, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE
        ) as process:
            if process.stderr is None:
                raise RuntimeError("the build has no log stream")
            reader = threading.Thread(
                target=read_events, args=(process.stderr, events), daemon=True
            )
            reader.start()
            self.follow(events)
        # A check that never started: its dependency failed, or nix
        # fetched its output.
        for check in pending:
            if check.state in OPEN_STATES:
                self.settle(check, State.CACHED)

    def follow(self, events: queue.Queue[Event | None]) -> None:
        while True:
            try:
                event = events.get(timeout=1.0)
            except queue.Empty:
                self.heartbeat()
                continue
            if event is None:
                return
            self.handle(event)
            self.heartbeat()

    def handle(self, event: Event) -> None:
        match event:
            case ErrorMessage(text):
                self.say_error(text)
            case BuildStarted(drv=drv):
                for check in self.checks_of.get(drv, []):
                    self.record(check, State.BUILDING)
        ended = self.builds.observe(event)
        if ended is not None:
            self.end_build(ended)

    def end_build(self, build: OpenBuild) -> None:
        checks = self.checks_of.get(build.drv)
        if checks is None:
            seconds = int(time.monotonic() - build.began)
            count = f"{self.builds.done} of {self.builds.expected} builds"
            self.console.say(
                f"finished {label(build.drv)} in {seconds} s, {count}"
            )
            return
        for check in checks:
            self.settle(check, State.BUILT)

    def settle(self, check: Check, present: State) -> None:
        """Give a check its last state, by whether its output exists."""
        state = present if self.in_store(check) else State.FAILED
        self.record(check, state)

    def in_store(self, check: Check) -> bool:
        result = subprocess.run(
            ["nix", "path-info", *self.config.nix_arguments, check.out],
            capture_output=True,
            check=False,
        )
        return result.returncode == 0

    def heartbeat(self, waiting: str | None = None) -> None:
        """Say what the run waits for, once it has been quiet for long."""
        if not self.console.quiet():
            return
        text = f"waiting: {waiting}" if waiting else self.builds.waiting()
        self.console.say(f"... {text}")

    def run_step(self, name: str, program: pathlib.Path) -> None:
        item = self.item(name)
        self.record(item, State.RUNNING)
        with (
            self.store.log_file(name).open("w") as log,
            child([str(program)], stdout=log, stderr=subprocess.STDOUT) as step,
        ):
            while step.poll() is None:
                self.heartbeat(f"running {name}")
                time.sleep(STEP_POLL_SECONDS)
        self.record(
            item, State.PASSED if step.returncode == 0 else State.FAILED
        )


def start(config: Config, store: Store) -> ExitCode:
    try:
        with store.claim():
            # The last run goes first, so that `status` never shows its
            # verdict for this one.
            store.clear()
            # An interrupt leaves by the `finally` blocks, which end
            # the children and give the claim back.
            signal.signal(signal.SIGTERM, lambda *_: sys.exit(ExitCode.FAILED))
            return Runner(config, store).execute()
    except RefusalError as refusal:
        print(f"gate: refused: {refusal}", file=sys.stderr)
        return ExitCode.REFUSED


def status(store: Store) -> ExitCode:
    run = store.load()
    if run is None:
        if store.holder_alive():
            print("gate: RUNNING: the run is starting")
            return ExitCode.RUNNING
        print(
            "gate: no run yet; start one with `nix run .#gate`", file=sys.stderr
        )
        return ExitCode.REFUSED
    result = verdict(run)
    print("\n".join([*run.title, *table(run), result.line]))
    if run.tree != fingerprint():
        print(
            "gate: STALE: the tree changed after this run; run the gate again"
        )
        return ExitCode.REFUSED
    return result.code


def show_log(store: Store, name: str, nix_arguments: Sequence[str]) -> ExitCode:
    run = store.load()
    item = (
        next((item for item in run.items if item.name == name), None)
        if run
        else None
    )
    if item is None:
        print(
            f"gate: no check or step is named '{name}';"
            " the names are in `nix run .#gate -- status`",
            file=sys.stderr,
        )
        return ExitCode.REFUSED
    if not isinstance(item, Check):
        log = store.log_file(name)
        if not log.exists():
            print(
                f"gate: '{name}' did not run in this run, so it has no log",
                file=sys.stderr,
            )
            return ExitCode.REFUSED
        print(log.read_text(), end="")
        return ExitCode.PASSED
    shown = subprocess.run(
        ["nix", "log", *nix_arguments, item.drv],
        stderr=subprocess.DEVNULL,
        check=False,
    )
    if shown.returncode == 0:
        return ExitCode.PASSED
    # A check whose dependency failed was never built and has no log.
    print(
        f"gate: '{name}' has no build log in this run. The errors of the run:"
    )
    errors = store.errors_file
    print(errors.read_text() if errors.exists() else "none", end="")
    return ExitCode.PASSED


def enter_dev_shell(
    name: str, nix_arguments: Sequence[str], arguments: Sequence[str]
) -> NoReturn:
    """Start the gate again inside a dev shell of the flake.

    A run then uses the tools of the project and not those the caller
    happens to have.
    """
    print(f"gate: entering the dev shell `{name}`", flush=True)
    os.environ[DEV_SHELL_MARK] = name
    gate = [sys.executable, __file__, *arguments]
    develop = ["nix", "develop", f".#{name}", *nix_arguments]
    os.execvp("nix", [*develop, "--command", *gate])


def parse_step(text: str) -> Step:
    name, _, program = text.partition("=")
    if not STEP_NAME.fullmatch(name) or name in OWN_STEPS:
        raise argparse.ArgumentTypeError(
            f"'{name}' cannot be a step name; use letters, digits, '.',"
            f" '_' and '-', and not {' or '.join(OWN_STEPS)}"
        )
    return Step(name, pathlib.Path(program))


def main(arguments: Sequence[str]) -> int:
    parser = argparse.ArgumentParser(prog="gate", description=__doc__)
    parser.add_argument("--system", required=True)
    parser.add_argument("--gitlint", required=True, type=pathlib.Path)
    parser.add_argument("--step", action="append", default=[], type=parse_step)
    parser.add_argument("--dev-shell")
    parser.add_argument("--nix-argument", action="append", default=[])
    commands = parser.add_subparsers(dest="command")
    commands.add_parser("status")
    commands.add_parser("log").add_argument("name")
    options = parser.parse_args(arguments)

    os.chdir(run_git("rev-parse", "--show-toplevel").strip())
    git_directory = pathlib.Path(
        run_git("rev-parse", "--absolute-git-dir").strip()
    )
    store = Store(git_directory / "gate")
    if options.command == "status":
        return status(store)
    if options.command == "log":
        return show_log(store, options.name, options.nix_argument)
    if options.dev_shell is not None and DEV_SHELL_MARK not in os.environ:
        enter_dev_shell(options.dev_shell, options.nix_argument, arguments)
    config = Config(
        options.system, options.gitlint, options.step, options.nix_argument
    )
    return start(config, store)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
