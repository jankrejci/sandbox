"""Body rules, and the rules that read the whole message."""

import dataclasses
import re
from collections.abc import Iterable

from gitlint.git import GitCommit
from gitlint.rules import CommitRule, RuleViolation

BULLET = re.compile(r"^- \S")
CONTINUATION = re.compile(r"^  \S")
CO_AUTHOR = re.compile(r"^Co-Authored-By: ", re.IGNORECASE)
SIGN_OFF = re.compile(r"^Signed-off-by:", re.IGNORECASE)

# A message says what changed and why. It must stand on its own after
# the plan it was written from is deleted.
PLAN_REFERENCE = re.compile(
    r"docs/plan/"
    r"|\b(?:step|phase|stage|milestone) \d+\b"
    r"|\b(?:per|following|according to|as in|see|part of|from) the plan\b",
    re.IGNORECASE,
)

EMOJI = re.compile(
    "["
    "‍"  # zero width joiner
    "⃣"  # combining keycap
    "⌀-⏿"  # technical symbols
    "☀-➿"  # miscellaneous symbols and dingbats
    "⬀-⯿"  # stars and arrows used as emoji
    "️"  # emoji presentation selector
    "\U0001f000-\U0001faff"  # pictographs, emoticons, transport, flags
    "]"
)


@dataclasses.dataclass(frozen=True)
class Line:
    """A line of a message with its number in the full message."""

    number: int
    text: str


def body_lines(commit: GitCommit) -> list[Line]:
    return [
        Line(number, text)
        for number, text in enumerate(commit.message.body, start=2)
    ]


def message_lines(commit: GitCommit) -> list[Line]:
    lines = commit.message.original.splitlines()
    return [Line(number, text) for number, text in enumerate(lines, start=1)]


def violations(
    rule: CommitRule, message: str, lines: Iterable[Line]
) -> list[RuleViolation]:
    return [
        RuleViolation(rule.id, message, line.text, line.number)
        for line in lines
    ]


class BodyBullets(CommitRule):
    name = "body-bullets"
    id = "UB1"

    def validate(self, commit: GitCommit) -> list[RuleViolation]:
        loose = []
        in_bullet = False
        for line in body_lines(commit):
            if not line.text.strip():
                in_bullet = False
            elif BULLET.match(line.text):
                in_bullet = True
            elif CO_AUTHOR.match(line.text) or SIGN_OFF.match(line.text):
                in_bullet = False
            elif not (in_bullet and CONTINUATION.match(line.text)):
                loose.append(line)
        message = (
            "Body line must start a `- ` bullet or continue one with two spaces"
        )
        return violations(self, message, loose)


class NoSignOff(CommitRule):
    name = "no-sign-off"
    id = "UB2"

    def validate(self, commit: GitCommit) -> list[RuleViolation]:
        signed = [
            line for line in body_lines(commit) if SIGN_OFF.match(line.text)
        ]
        return violations(self, "Message must not carry Signed-off-by", signed)


class NoPlanReference(CommitRule):
    name = "no-plan-reference"
    id = "UB3"

    def validate(self, commit: GitCommit) -> list[RuleViolation]:
        referring = [
            line
            for line in message_lines(commit)
            if PLAN_REFERENCE.search(line.text)
        ]
        return violations(self, "Message must not refer to a plan", referring)


class NoEmoji(CommitRule):
    name = "no-emoji"
    id = "UB4"

    def validate(self, commit: GitCommit) -> list[RuleViolation]:
        marked = [
            line for line in message_lines(commit) if EMOJI.search(line.text)
        ]
        return violations(self, "Message must not contain emoji", marked)
