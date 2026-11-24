"""Exercise the gate hook on the commands it must pass and refuse."""

import json
import os
import pathlib
import subprocess
import sys
import time
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
HOOK = pathlib.Path(
    os.environ.get("GATE_HOOK", ROOT / "sets/core/hooks/gate_invocation.py")
)

HOOK_REFUSED = 2
HOOK_SECONDS = 20.0
LARGE_COMMAND = 300_000

HOOK_PASSES = (
    "ls -la",
    "nix run .#gate",
    "nix run .#gate 2>&1",
    "nix run .#gate -- status",
    "nix run .#gate -- log commit-messages",
    "git status\nnix run .#gate -- status",
    # Another app, and a name that only starts like the gate's.
    "nix run .#gitlint | tail",
    "nix run .#gateway | tail",
    # The gate named in an argument is not a gate that runs.
    'grep -rn "nix run .#gate -- status" docs/',
    "rg -n 'nix run .#gate | tail' .",
    'git commit -m "docs: Describe the gate\n\nRun `nix run .#gate` first."',
    'git commit -m "docs: Describe the gate\n\nA nix run .#gate | tail fails."',
    # Text over several lines is not a command either.
    'git commit -m "docs: Describe the gate\n\nnix run .#gate | tail\nfails."',
    "cat >notes.md <<EOF\nnix run .#gate -- log alpha | head\nEOF",
    "git commit -F - <<'EOF'\ndocs: Describe it\n\nnix run .#gate | tail\nEOF",
    "git commit -m \"$(cat <<'EOF'\nit's\nnix run .#gate | tail\nEOF\n)\"",
    # A variable in the text does not make it a command.
    'git commit -m "docs: Use $name; nix run .#gate | tail is refused"',
    'echo "$HOME" && grep -rn "x; nix run .#gate | tail" docs',
    # A comment is not part of the command.
    "# run the gate\nnix run .#gate",
    "nix run .#gate  # every check",
)

HOOK_REFUSALS = (
    "nix run .#gate | tail -n 20",
    "nix run .#gate|tail",
    "cd sub && nix run .#gate",
    "nix run .#gate > out.txt",
    "nix run .#gate &",
    "nix run .#gate -- status; echo done",
    "nix run .#gate -- log",
    "git status\nnix run .#gate && git push",
    # Another flake, a wrapper and a variable in front.
    "nix run ./other#gate",
    "timeout 60 nix run .#gate",
    "FOO=1 nix run .#gate | tail",
    "timeout -k 5 600 nix run .#gate | tail -20",
    "if nix run .#gate | tail -5; then echo ok; fi",
    "! nix run .#gate 2>&1 | tail",
    # A gate behind the end of a text over several lines.
    "cat >notes.md <<EOF\nsome text\nEOF\nnix run .#gate | tail",
    'echo "one\ntwo" && nix run .#gate',
    # The same command in another spelling.
    "nix run '.#gate' | tail -5",
    'nix run ".#gate" | tail -5',
    'nix run .#"gate" | tail',
    "nix run -L .#gate | tail -5",
    "nix run --quiet .#gate 2>&1 | grep FAILED",
    "nix run \\\n  .#gate | tail",
    'echo "$(nix run .#gate | tail -1)"',
    "x=`nix run .#gate | tail -1`",
    # What stands on another line still reaches the gate.
    "cd sub\nnix run .#gate",
    "{\nnix run .#gate\n} | tail -5",
    "if true; then\nnix run .#gate\nfi | tail",
    # A wrapper the hook has no name for.
    "sleep 1 & nix run .#gate | tail",
    "nix develop -c nix run .#gate | tail",
    "watch -n5 nix run .#gate -- status",
    # Text that only looks like a quote or a here-document.
    "# don't pipe it\nnix run .#gate | tail",
    "x=$((1 << n))\nnix run .#gate | tail",
    "cat <<'PY-END'\ntext\nPY-END\nnix run .#gate | tail",
)


class HookTest(unittest.TestCase):
    def hook(self, tool_call: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(HOOK)],
            input=tool_call,
            capture_output=True,
            text=True,
            check=False,
        )

    def hook_on(self, command: str) -> subprocess.CompletedProcess[str]:
        tool_call = {"tool_name": "Bash", "tool_input": {"command": command}}
        return self.hook(json.dumps(tool_call))

    def test_approved_forms_and_mentions_pass(self) -> None:
        for command in HOOK_PASSES:
            with self.subTest(command=command):
                self.assertEqual(self.hook_on(command).returncode, 0)

    def test_anything_around_a_gate_command_is_refused(self) -> None:
        for command in HOOK_REFUSALS:
            with self.subTest(command=command):
                result = self.hook_on(command)
                self.assertEqual(result.returncode, HOOK_REFUSED)
                self.assertIn("nix run .#gate -- log <name>", result.stderr)

    def test_refusal_names_the_line(self) -> None:
        result = self.hook_on("git status\nnix run .#gate | tail")
        self.assertIn("refused: nix run .#gate | tail", result.stderr)

    def test_command_is_found_behind_a_key_that_names_it(self) -> None:
        tool_input = {
            "description": 'the "command": nix run .#gate | tail',
            "command": "ls",
        }
        result = self.hook(json.dumps({"tool_input": tool_input}))
        self.assertEqual(result.returncode, 0)

    def test_large_command_does_not_stall_the_hook(self) -> None:
        began = time.monotonic()
        result = self.hook_on(f"echo {'x' * LARGE_COMMAND} # see the #gate")
        self.assertEqual(result.returncode, 0)
        self.assertLess(time.monotonic() - began, HOOK_SECONDS)


if __name__ == "__main__":
    unittest.main()
