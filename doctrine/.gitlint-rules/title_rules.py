"""Title rules: the `prefix: Capitalised summary` shape and banned words."""

import re
from typing import ClassVar

from gitlint.git import GitCommit
from gitlint.options import ListOption
from gitlint.rules import CommitMessageTitle, LineRule, RuleViolation

# One or more lowercase prefixes, then a summary that starts with a
# capital, a digit or a backticked name.
TITLE_SHAPE = re.compile(r"^(?:[a-z0-9][a-z0-9_./-]*: )+[A-Z0-9`]")
# The punctuation and brackets that can stand around a word of a title.
AROUND_A_WORD = ":,.;()[]{}<>\"'`"


def prefixes(title: str) -> list[str]:
    """List every colon-separated prefix of the title."""
    return [part.strip() for part in title.split(": ")[:-1]]


class TitleFormat(LineRule):
    name = "title-format"
    id = "UT1"
    target = CommitMessageTitle

    def validate(self, line: str, _commit: GitCommit) -> list[RuleViolation]:
        if TITLE_SHAPE.match(line):
            return []
        message = "Title must read `prefix: Capitalised summary`"
        return [RuleViolation(self.id, message, line)]


class TitleBannedWords(LineRule):
    name = "title-banned-words"
    id = "UT2"
    target = CommitMessageTitle
    options_spec: ClassVar[list[ListOption]] = [
        ListOption("words", [], "Words a title must not contain")
    ]

    def validate(self, line: str, _commit: GitCommit) -> list[RuleViolation]:
        # Split on whitespace and not on word boundaries, so that a word
        # ending in punctuation, such as `fixup!`, is still found.
        words = [word.strip(AROUND_A_WORD).lower() for word in line.split()]
        present = {*words, *(word.rstrip("!") for word in words)}
        return [
            RuleViolation(
                self.id, f"Title contains the banned word '{word}'", line
            )
            for word in self.options["words"].value
            if word.lower() in present
        ]


class TitleBannedPrefix(LineRule):
    name = "title-banned-prefix"
    id = "UT3"
    target = CommitMessageTitle
    options_spec: ClassVar[list[ListOption]] = [
        ListOption("prefixes", [], "Prefixes a title must not use")
    ]

    def validate(self, line: str, _commit: GitCommit) -> list[RuleViolation]:
        banned = {prefix.lower() for prefix in self.options["prefixes"].value}
        return [
            RuleViolation(
                self.id, f"Title uses the banned prefix '{prefix}:'", line
            )
            for prefix in prefixes(line)
            if prefix.lower() in banned
        ]
