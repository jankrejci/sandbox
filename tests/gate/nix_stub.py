"""Stand in for `nix` in the gate test.

The flake it pretends to read has the checks `alpha` and `beta`, and
its store is `$STUB_DIR/store`. A file of one of these names in
`$STUB_DIR` changes what it does:

    beta-fails  the build of `beta` fails and leaves no log
    no-checks   the flake has no checks
    hold        a build that began does not end while the file exists

It writes each call to `$STUB_DIR/calls`, and `develop` runs its command
with `STUB_DEV_SHELL` set to the name of the shell.
"""

import json
import os
import pathlib
import sys
import time
from collections.abc import Sequence

STUB = pathlib.Path(os.environ["STUB_DIR"])
STORE = STUB / "store"
STORE_HASH = "0" * 32
CHECKS = ("alpha", "beta")
BUILD_ACTIVITY = 105
HOLD_POLL_SECONDS = 0.05


def flag(name: str) -> bool:
    return (STUB / name).exists()


def output_of(check: str) -> pathlib.Path:
    return STORE / f"{STORE_HASH}-{check}"


def emit(event: dict[str, object]) -> None:
    print("@nix " + json.dumps(event), file=sys.stderr, flush=True)


def plan() -> dict[str, dict[str, str]]:
    if flag("no-checks"):
        return {}
    return {
        check: {"drv": f"{output_of(check)}.drv", "out": str(output_of(check))}
        for check in CHECKS
    }


def build(targets: Sequence[str]) -> int:
    STORE.mkdir(parents=True, exist_ok=True)
    code = 0
    drvs = [target.removesuffix("^*") for target in targets if ".drv" in target]
    for activity, drv in enumerate(drvs, start=1):
        output = pathlib.Path(drv.removesuffix(".drv"))
        if output.exists():
            continue
        emit(
            {
                "action": "start",
                "id": activity,
                "type": BUILD_ACTIVITY,
                "fields": [drv, "", 1, 1],
            }
        )
        while flag("hold"):
            time.sleep(HOLD_POLL_SECONDS)
        if "beta" in drv and flag("beta-fails"):
            message = (
                f"error: builder for '{drv}' failed\n > beta: the build failed"
            )
            emit({"action": "msg", "level": 0, "msg": message})
            code = 1
        else:
            output.touch()
        emit({"action": "stop", "id": activity})
    return code


def main(arguments: Sequence[str]) -> int:
    with (STUB / "calls").open("a") as calls:
        calls.write(" ".join(arguments) + "\n")
    match arguments:
        case ["flake", *_]:
            print("evaluated every output")
        case ["eval", *_]:
            print(json.dumps(plan()))
        case ["path-info", *_, path]:
            return 0 if pathlib.Path(path).exists() else 1
        case ["log", *_, drv]:
            if "beta" in drv and flag("beta-fails"):
                return 1
            print(f"the build log of {drv}")
        case ["build", *targets]:
            return build(targets)
        case ["develop", shell, *rest] if "--command" in rest:
            command = rest[rest.index("--command") + 1 :]
            os.environ["STUB_DEV_SHELL"] = shell
            os.execvp(command[0], command)
        case _:
            print(f"nix stub: unexpected command: {arguments}", file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
