"""Copy the pinned doctrine files into a checkout, and check the copies.

Usage: sync.py --pinned <tree> write --facts <file> --owned <file>
                 [--settings <file>] [<target-dir>]
       sync.py --pinned <tree> check-drift <root>
       sync.py --pinned <tree> check-setup --facts <file>
                 [--settings <file>] <root>

`write` is the sync. Its target is the git top level unless one is
given. The manifest, `.claude/doctrine.lock`, lists every file the sync
wrote and its hash, and only a file in the manifest is ever overwritten
or removed. A manifest file the project edited, or a file the sync
wants to write that the project already has, stops the sync before
anything changes.

The owned list names the paths the project took out of the sync. A
path there that an earlier sync wrote now belongs to the project: it
leaves the manifest and the file stays as it is.

`check-drift` fails when a synced file in the root differs from the
pinned one. `check-setup` fails when the project's facts file lacks a
fact of the template or still holds a placeholder, or its settings do
not run a synced hook as the given settings do.
"""

import argparse
import dataclasses
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
from collections.abc import Mapping, Sequence, Set

LOCK = pathlib.Path(".claude/doctrine.lock")
PROJECT_FACTS = pathlib.Path(".claude/project.md")
SETTINGS = pathlib.Path(".claude/settings.json")
SKILLS = pathlib.Path(".claude/skills")
# Other agent programs look for skills here.
SKILLS_LINK = pathlib.Path(".agents/skills")
HOOK_PATH = re.compile(r"\.claude/hooks/[^\"\s]+")
# A matcher that runs a hook on every tool.
EVERY_TOOL = frozenset({"", "*"})
FILE_MODE = 0o644
# A fact is a list line `- <name>: <value>`, in the template and in
# the project's file.
FACT = re.compile(r"^- ([^:*`]+): (.*)$", re.MULTILINE)
# The value of a fact in the template. A project replaces each one.
PLACEHOLDER = "<fill in>"
SYNC_HINT = "run `nix run .#sync-doctrine` and commit the result"


def read_manifest(path: pathlib.Path) -> dict[str, str]:
    """Read a manifest into a map from each path to its hash."""
    manifest = {}
    for line in path.read_text().splitlines():
        digest, _, name = line.partition("  ")
        manifest[name] = digest
    return manifest


def hash_of(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def differs(name: str, digest: str) -> bool:
    path = pathlib.Path(name)
    return path.is_file() and hash_of(path) != digest


def find_problems(
    old: Mapping[str, str], new: Mapping[str, str], owned: Set[str]
) -> list[str]:
    """List what the sync would have to overwrite and may not."""
    edited = [
        f"{name}: edited by hand since the last sync"
        for name, digest in old.items()
        if name not in owned and differs(name, digest)
    ]
    foreign = [
        f"{name}: exists and was not written by the sync"
        for name, digest in new.items()
        if name not in old and differs(name, digest)
    ]
    return sorted(edited + foreign)


def remove_dropped(
    old: Mapping[str, str], new: Mapping[str, str], owned: Set[str]
) -> int:
    """Remove the files the pinned tree no longer has, and count them."""
    removed = 0
    for name in old:
        path = pathlib.Path(name)
        if name in new or name in owned or not path.is_file():
            continue
        path.unlink()
        removed += 1
        for parent in path.parents:
            if parent == pathlib.Path() or any(parent.iterdir()):
                break
            parent.rmdir()
    return removed


def install(source: pathlib.Path, target: pathlib.Path) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)
    target.chmod(FILE_MODE)


def write_pinned(pinned: pathlib.Path, new: Mapping[str, str]) -> int:
    """Write the files that are missing or stale, and count them."""
    written = 0
    for name, digest in new.items():
        path = pathlib.Path(name)
        if not path.is_file() or hash_of(path) != digest:
            install(pinned / name, path)
            written += 1
    install(pinned / LOCK, LOCK)
    return written


def link_skills() -> None:
    if (
        SKILLS.is_dir()
        and not SKILLS_LINK.is_symlink()
        and not SKILLS_LINK.exists()
    ):
        SKILLS_LINK.parent.mkdir(exist_ok=True)
        SKILLS_LINK.symlink_to(pathlib.Path("..") / SKILLS)


@dataclasses.dataclass(frozen=True)
class HookEntry:
    """One hook command of a settings file, and when it runs."""

    event: str
    matcher: str
    command: str

    def runs(self, wanted: "HookEntry") -> bool:
        """Tell if this entry runs the wanted command where it is wanted."""
        return (
            self.event == wanted.event
            and self.command == wanted.command
            and (
                self.matcher in EVERY_TOOL
                or wanted.matcher in self.matcher.split("|")
            )
        )

    def hook(self) -> str:
        path = HOOK_PATH.search(self.command)
        return path.group() if path else self.command


def as_dict(value: object) -> dict[str, object]:
    return value if isinstance(value, dict) else {}


def as_list(value: object) -> list[object]:
    return value if isinstance(value, list) else []


def hook_entries(path: pathlib.Path) -> list[HookEntry]:
    """Read the hook commands of a settings file.

    A file that is missing or is not JSON runs no hook.
    """
    try:
        settings: object = json.loads(path.read_text())
    except (OSError, json.JSONDecodeError):
        return []
    entries = []
    for event, groups in as_dict(as_dict(settings).get("hooks")).items():
        for group in map(as_dict, as_list(groups)):
            matcher = group.get("matcher")
            for hook in map(as_dict, as_list(group.get("hooks"))):
                command = hook.get("command")
                if isinstance(command, str):
                    entries.append(
                        HookEntry(
                            event,
                            matcher if isinstance(matcher, str) else "",
                            command,
                        )
                    )
    return entries


def unregistered_hooks(wanted: pathlib.Path | None) -> list[str]:
    """Say which hooks of the wanted settings the project does not run.

    A synced hook does nothing until the settings run it, and a Python
    hook only with the interpreter the wanted settings name.
    """
    if wanted is None:
        return []
    present = hook_entries(SETTINGS)
    return [
        f"{SETTINGS} does not run {entry.hook()}; under {entry.event} with"
        f" the matcher '{entry.matcher}', set the command to: {entry.command}"
        for entry in hook_entries(wanted)
        if not any(other.runs(entry) for other in present)
    ]


def fact_problems(template: pathlib.Path) -> list[str]:
    """Say which facts of the template the project's file has not given."""
    text = PROJECT_FACTS.read_text() if PROJECT_FACTS.is_file() else ""
    facts = dict(FACT.findall(text))
    problems = []
    for name, _ in FACT.findall(template.read_text()):
        if name not in facts:
            problems.append(f"{PROJECT_FACTS} lacks the fact '{name}'")
        elif PLACEHOLDER in facts[name]:
            problems.append(
                f"{PROJECT_FACTS} has no value for the fact '{name}';"
                f" replace `{PLACEHOLDER}`, with `none` when it does not apply"
            )
    return problems


def write_templates(facts: pathlib.Path, settings: pathlib.Path | None) -> None:
    """Start the files the project owns, where it has none yet."""
    if not PROJECT_FACTS.exists():
        install(facts, PROJECT_FACTS)
        print(
            f"sync-doctrine: wrote a template {PROJECT_FACTS};"
            " fill in the project's facts"
        )
    if settings is not None and not SETTINGS.exists():
        install(settings, SETTINGS)
        print(f"sync-doctrine: wrote {SETTINGS}, which runs the synced hooks")
    for problem in unregistered_hooks(settings):
        print(f"sync-doctrine: {problem}")


def git_top_level() -> pathlib.Path:
    result = subprocess.run(
        ["git", "rev-parse", "--show-toplevel"],
        check=True,
        capture_output=True,
        text=True,
    )
    return pathlib.Path(result.stdout.strip())


def write(
    pinned: pathlib.Path,
    facts: pathlib.Path,
    settings: pathlib.Path | None,
    owned: Set[str],
) -> int:
    old = read_manifest(LOCK) if LOCK.is_file() else {}
    new = read_manifest(pinned / LOCK)
    problems = find_problems(old, new, owned)
    if problems:
        print("sync-doctrine: stopped, nothing was changed:", file=sys.stderr)
        for problem in problems:
            print(f"  {problem}", file=sys.stderr)
        print(
            "Make the change in the doctrine repository, or restore the"
            " file,\nor list the path in `exclude` so the project owns it.",
            file=sys.stderr,
        )
        return 1

    removed = remove_dropped(old, new, owned)
    written = write_pinned(pinned, new)
    link_skills()
    print(
        f"sync-doctrine: {written} written, {removed} removed,"
        f" {len(new)} files managed"
    )
    write_templates(facts, settings)
    return 0


def check_drift(pinned: pathlib.Path) -> int:
    if not LOCK.is_file():
        print(f"doctrine-drift: no {LOCK}; {SYNC_HINT}", file=sys.stderr)
        return 1
    problems = []
    for name, digest in read_manifest(pinned / LOCK).items():
        if not pathlib.Path(name).is_file():
            problems.append(f"missing: {name}")
        elif differs(name, digest):
            problems.append(f"differs: {name}")
    if LOCK.read_bytes() != (pinned / LOCK).read_bytes():
        problems.append(f"stale: {LOCK}")
    if not problems:
        return 0
    for problem in problems:
        print(problem, file=sys.stderr)
    print(f"doctrine-drift: {SYNC_HINT}", file=sys.stderr)
    return 1


def check_setup(facts: pathlib.Path, settings: pathlib.Path | None) -> int:
    problems = fact_problems(facts) + unregistered_hooks(settings)
    for problem in problems:
        print(f"doctrine-setup: {problem}", file=sys.stderr)
    return 1 if problems else 0


def absolute(text: str) -> pathlib.Path:
    """Read a path argument so that it holds after a change of directory."""
    return pathlib.Path(text).resolve()


def parse(arguments: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="sync.py")
    parser.add_argument("--pinned", required=True, type=absolute)
    commands = parser.add_subparsers(dest="command", required=True)

    sync = commands.add_parser("write")
    sync.add_argument("--facts", required=True, type=absolute)
    sync.add_argument("--owned", required=True, type=absolute)
    sync.add_argument("--settings", type=absolute)
    sync.add_argument("root", nargs="?", type=absolute)

    drift = commands.add_parser("check-drift")
    drift.add_argument("root", type=absolute)

    setup = commands.add_parser("check-setup")
    setup.add_argument("--facts", required=True, type=absolute)
    setup.add_argument("--settings", type=absolute)
    setup.add_argument("root", type=absolute)

    return parser.parse_args(arguments)


def main(arguments: Sequence[str]) -> int:
    options = parse(arguments)
    os.chdir(options.root or git_top_level())
    if options.command == "check-drift":
        return check_drift(options.pinned)
    if options.command == "check-setup":
        return check_setup(options.facts, options.settings)
    owned = set(options.owned.read_text().splitlines()) - {""}
    return write(options.pinned, options.facts, options.settings, owned)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
