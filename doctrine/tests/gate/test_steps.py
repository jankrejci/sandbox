"""Exercise how the gate runs one step, in the process of the test."""

import contextlib
import io
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, os.environ.get("GATE_LIB", str(ROOT / "lib")))

import gate  # noqa: E402  # the line above is what finds it

SLOW_STEP = "import time\ntime.sleep(0.5)"


class StepTest(unittest.TestCase):
    def setUp(self) -> None:
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.work = pathlib.Path(scratch.name)
        identity = ["-c", "user.name=test", "-c", "user.email=test@example.org"]
        for arguments in (
            ["init", "--quiet"],
            [*identity, "commit", "--quiet", "--allow-empty", "-m", "a: B"],
        ):
            subprocess.run(["git", *arguments], cwd=self.work, check=True)

    def test_slow_step_says_what_the_run_waits_for(self) -> None:
        program = self.work / "slow"
        program.write_text(f"#!{sys.executable}\n{SLOW_STEP}\n")
        program.chmod(0o755)
        config = gate.Config("test-system", program, [], [])
        store = gate.Store(self.work / ".git" / "gate")
        output = io.StringIO()
        with (
            contextlib.chdir(self.work),
            contextlib.redirect_stdout(output),
            # No silence is short enough to pass without a line.
            mock.patch.object(gate, "QUIET_SECONDS", 0.0),
            store.claim(),
        ):
            store.clear()
            runner = gate.Runner(config, store)
            runner.run_step(gate.COMMIT_MESSAGES, program)
        self.assertIn("... waiting: running commit-messages", output.getvalue())
        self.assertIn("passed  commit-messages", output.getvalue())


if __name__ == "__main__":
    unittest.main()
