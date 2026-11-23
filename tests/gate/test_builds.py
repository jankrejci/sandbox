"""Exercise how the gate reads the log of a build, without a build."""

import json
import os
import pathlib
import sys
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, os.environ.get("GATE_LIB", str(ROOT / "lib")))

import gate  # noqa: E402  # the line above is what finds it

HASH = "0" * 32
ALPHA = f"/nix/store/{HASH}-alpha.drv"
BETA = f"/nix/store/{HASH}-beta.drv"


def line(**event: object) -> str:
    return "@nix " + json.dumps(event)


class EventTest(unittest.TestCase):
    def test_lines_the_gate_acts_on(self) -> None:
        build = gate.BUILD_ACTIVITY
        cases = {
            line(action="start", id=7, type=build, fields=[ALPHA, "", 1, 1]): (
                gate.BuildStarted(7, ALPHA)
            ),
            line(action="start", id=8, type=gate.FETCH_ACTIVITY): (
                gate.FetchStarted(8)
            ),
            line(action="start", id=9, type=gate.BUILDS_ACTIVITY): (
                gate.CountStarted(9)
            ),
            line(
                action="result",
                id=9,
                type=gate.PROGRESS_RESULT,
                fields=[1, 4, 0, 0],
            ): gate.Progress(9, 4),
            line(action="stop", id=7): gate.Stopped(7),
            line(action="msg", level=0, msg="\x1b[31;1merror:\x1b[0m no"): (
                gate.ErrorMessage("error: no")
            ),
        }
        for text, event in cases.items():
            with self.subTest(text=text):
                self.assertEqual(gate.parse_event(text), event)

    def test_other_lines_are_dropped(self) -> None:
        for text in (
            "building alpha",
            "@nix not json",
            line(action="msg", level=3, msg="a note"),
            line(action="start", id=7, type=0),
            line(action="start", id=7, type=gate.BUILD_ACTIVITY),
        ):
            with self.subTest(text=text):
                self.assertIsNone(gate.parse_event(text))


class BuildsTest(unittest.TestCase):
    def test_stop_ends_the_build_it_names_and_counts_it(self) -> None:
        builds = gate.Builds()
        builds.observe(gate.BuildStarted(1, ALPHA))
        builds.observe(gate.BuildStarted(2, BETA))
        self.assertEqual(builds.waiting(), "building alpha, beta")

        ended = builds.observe(gate.Stopped(1))
        if ended is None:
            raise self.failureException("the stop ended no build")
        self.assertEqual(ended.drv, ALPHA)
        self.assertEqual(builds.done, 1)
        self.assertEqual(builds.waiting(), "building beta")
        self.assertIsNone(builds.observe(gate.Stopped(1)))

    def test_only_the_count_activity_sets_the_expected_builds(self) -> None:
        builds = gate.Builds()
        builds.observe(gate.CountStarted(5))
        builds.observe(gate.Progress(6, 99))
        builds.observe(gate.Progress(5, 12))
        self.assertEqual(builds.expected, 12)

    def test_downloads_are_named_when_no_build_is_open(self) -> None:
        builds = gate.Builds()
        builds.observe(gate.FetchStarted(3))
        builds.observe(gate.FetchStarted(4))
        builds.observe(gate.Stopped(3))
        self.assertEqual(builds.waiting(), "waiting: nix, 1 downloads open")

    def test_long_list_of_builds_is_cut(self) -> None:
        builds = gate.Builds()
        count = gate.SHOWN_BUILDS + 2
        for activity in range(count):
            builds.observe(gate.BuildStarted(activity, ALPHA))
        self.assertTrue(builds.waiting().endswith(" and 2 more"))


if __name__ == "__main__":
    unittest.main()
