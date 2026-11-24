"""Exercise the gate on a scratch repository."""

import os
import pathlib
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
GATE = pathlib.Path(os.environ.get("GATE_LIB", ROOT / "lib")) / "gate.py"
NIX_STUB = pathlib.Path(__file__).with_name("nix_stub.py")

BUILD_WAIT_SECONDS = 60.0
POLL_SECONDS = 0.1


def write_program(path: pathlib.Path, source: str) -> None:
    path.write_text(f"#!{sys.executable}\n{source}\n")
    path.chmod(0o755)


class GateTest(unittest.TestCase):
    def setUp(self) -> None:
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        work = pathlib.Path(scratch.name)
        self.stub = work / "stub"
        self.repo = work / "repo"
        (self.stub / "bin").mkdir(parents=True)
        self.repo.mkdir()

        stub = f"runpy.run_path({str(NIX_STUB)!r}, run_name='__main__')"
        write_program(self.stub / "bin/nix", f"import runpy\n{stub}")
        write_program(self.stub / "lint", "print('lint: clean')")
        shell = "os.environ.get('STUB_DEV_SHELL')"
        write_program(
            self.stub / "extra",
            f"import os\nprint('extra: ran')\nprint('shell:', {shell})",
        )
        self.steps = {"extra": self.stub / "extra"}
        self.environment = {
            **os.environ,
            "PATH": f"{self.stub / 'bin'}:{os.environ['PATH']}",
            "STUB_DIR": str(self.stub),
        }
        self.git("init", "--quiet")
        (self.repo / "file").write_text("one\n")
        self.commit("area: Add the file")

    def git(self, *arguments: str) -> None:
        identity = ["-c", "user.name=test", "-c", "user.email=test@example.org"]
        subprocess.run(
            ["git", *identity, *arguments], cwd=self.repo, check=True
        )

    def commit(self, title: str) -> None:
        self.git("add", "-A")
        self.git("commit", "--quiet", "-m", title)

    def command(self, *arguments: str) -> list[str]:
        steps = [f"--step={name}={path}" for name, path in self.steps.items()]
        return [
            sys.executable,
            str(GATE),
            "--system=test-system",
            f"--gitlint={self.stub / 'lint'}",
            *steps,
            *arguments,
        ]

    def gate(self, *arguments: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            self.command(*arguments),
            cwd=self.repo,
            env=self.environment,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            check=False,
        )

    def set_flag(self, name: str, on: bool = True) -> None:
        if on:
            (self.stub / name).touch()
        else:
            (self.stub / name).unlink()

    def calls(self) -> list[str]:
        calls = self.stub / "calls"
        return calls.read_text().splitlines() if calls.exists() else []

    def wait_for_held_build(self) -> subprocess.CompletedProcess[str]:
        deadline = time.monotonic() + BUILD_WAIT_SECONDS
        while time.monotonic() < deadline:
            # A `status` before the build could take the lock from the
            # run that is starting.
            if any(call.startswith("build") for call in self.calls()):
                status = self.gate("status")
                if "building alpha" in status.stdout:
                    return status
            time.sleep(POLL_SECONDS)
        raise self.failureException("the held build did not begin")

    def test_status_without_a_run(self) -> None:
        result = self.gate("status")
        self.assertEqual(result.returncode, 2)
        self.assertIn("no run yet", result.stdout)

    def test_run_builds_every_check_and_runs_every_step(self) -> None:
        result = self.gate()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("passed  alpha", result.stdout)
        self.assertIn("passed  extra", result.stdout)
        self.assertIn("gate: PASSED: 5 of 5", result.stdout)

        status = self.gate("status")
        self.assertEqual(status.returncode, 0, status.stdout)
        self.assertIn("checks: 0 cached, 2 built, 0 building", status.stdout)
        self.assertIn("passed   commit-messages", status.stdout)

    def test_check_in_the_store_is_not_built_again(self) -> None:
        self.gate()
        result = self.gate()
        self.assertIn("2 of 2 checks are already in the store", result.stdout)
        self.assertIn("checks: 2 cached, 0 built", self.gate("status").stdout)

    def test_log_of_a_check_and_of_a_step(self) -> None:
        self.gate()
        self.assertIn("the build log of", self.gate("log", "alpha").stdout)
        self.assertIn("extra: ran", self.gate("log", "extra").stdout)
        unknown = self.gate("log", "gamma")
        self.assertEqual(unknown.returncode, 2)
        self.assertIn("no check or step is named 'gamma'", unknown.stdout)

    def test_log_of_a_step_that_did_not_run(self) -> None:
        self.set_flag("no-checks")
        self.gate()
        result = self.gate("log", "extra")
        self.assertEqual(result.returncode, 2)
        self.assertIn("'extra' did not run in this run", result.stdout)

    def test_killed_run_does_not_block_the_next(self) -> None:
        self.set_flag("hold")
        with subprocess.Popen(
            self.command(),
            cwd=self.repo,
            env=self.environment,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        ) as first:
            self.wait_for_held_build()
            first.kill()
        self.set_flag("hold", on=False)
        result = self.gate()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_uncommitted_tree_is_gated_and_named(self) -> None:
        (self.repo / "other").write_text("two\n")
        result = self.gate()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("with uncommitted changes", result.stdout)
        self.assertIn("untracked, not seen by the flake: other", result.stdout)

    def test_run_is_stale_once_the_tree_changes(self) -> None:
        (self.repo / "other").write_text("two\n")
        self.gate()
        self.assertEqual(self.gate("status").returncode, 0)

        (self.repo / "other").write_text("three\n")
        changed = self.gate("status")
        self.assertEqual(changed.returncode, 2)
        self.assertIn("gate: STALE", changed.stdout)

        self.gate()
        self.commit("area: Add the other file")
        self.assertIn("gate: STALE", self.gate("status").stdout)

    def test_failing_check_fails_the_gate_and_the_rest_goes_on(self) -> None:
        self.set_flag("beta-fails")
        result = self.gate()
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("beta: the build failed", result.stdout)
        self.assertIn("FAILED  beta", result.stdout)
        self.assertIn("passed  alpha", result.stdout)
        self.assertIn("passed  commit-messages", result.stdout)
        self.assertIn("gate: FAILED: 1 of 5 failed", result.stdout)

        status = self.gate("status")
        self.assertEqual(status.returncode, 1)
        self.assertIn("FAILED   beta", status.stdout)
        self.assertIn("1 built, 0 building, 0 queued, 1 failed", status.stdout)
        # A check with no build log gets the errors of the run.
        self.assertIn("beta: the build failed", self.gate("log", "beta").stdout)

    def test_second_run_is_refused_while_one_is_in_progress(self) -> None:
        self.set_flag("hold")
        with subprocess.Popen(
            self.command(),
            cwd=self.repo,
            env=self.environment,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        ) as first:
            status = self.wait_for_held_build()
            second = self.gate()
            self.set_flag("hold", on=False)
            first.wait()
        self.assertEqual(second.returncode, 2)
        self.assertIn("a run is in progress", second.stdout)
        self.assertEqual(status.returncode, 3)
        self.assertIn("building alpha", status.stdout)
        self.assertIn("gate: RUNNING", status.stdout)
        self.assertEqual(self.gate("status").returncode, 0)

    def test_step_with_the_name_of_a_check_is_refused(self) -> None:
        self.steps = {"alpha": self.stub / "extra"}
        result = self.gate()
        self.assertEqual(result.returncode, 2)
        self.assertIn("the check 'alpha' has the name of a step", result.stdout)
        # The refused run does not read as passed.
        status = self.gate("status")
        self.assertEqual(status.returncode, 2)
        self.assertIn("gate: REFUSED", status.stdout)

    def test_step_with_a_name_the_gate_cannot_keep_is_refused(self) -> None:
        for name in ("a/b", "flake-eval", "commit-messages"):
            with self.subTest(name=name):
                self.steps = {name: self.stub / "extra"}
                result = self.gate()
                self.assertEqual(result.returncode, 2)
                self.assertIn(f"'{name}' cannot be a step name", result.stdout)

    def test_run_of_another_version_reads_as_no_run(self) -> None:
        self.gate()
        (self.repo / ".git/gate/run.json").write_text('{"version": 0}')
        result = self.gate("status")
        self.assertEqual(result.returncode, 2)
        self.assertIn("no run yet", result.stdout)

    def test_word_behind_a_command_is_refused(self) -> None:
        self.gate()
        self.assertEqual(self.gate("status", "alpha").returncode, 2)
        self.assertEqual(self.gate("log").returncode, 2)

    def test_flake_without_checks_is_refused(self) -> None:
        self.set_flag("no-checks")
        result = self.gate()
        self.assertEqual(result.returncode, 2)
        self.assertIn("the flake has no checks", result.stdout)

    def test_run_enters_the_dev_shell_first(self) -> None:
        result = self.gate("--dev-shell=tools")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("entering the dev shell `tools`", result.stdout)
        self.assertIn("shell: .#tools", self.gate("log", "extra").stdout)

    def test_nix_arguments_reach_every_nix_command(self) -> None:
        jobs = ("--nix-argument=--max-jobs", "--nix-argument=4")
        self.gate("--dev-shell=tools", *jobs)
        self.gate(*jobs, "log", "alpha")
        commands = (
            "develop",
            "eval",
            "path-info",
            "build",
            "flake check",
            "log",
        )
        for command in commands:
            with self.subTest(command=command):
                matching = [
                    call for call in self.calls() if call.startswith(command)
                ]
                self.assertTrue(matching)
                self.assertIn("--max-jobs 4", matching[0])


if __name__ == "__main__":
    unittest.main()
