"""Fail when an agent instruction file names a path that does not exist.

Usage: instruction_paths.py <root> <min-files>

Scans `CLAUDE.md` and every markdown file under `.claude/` in the
root. A backticked token is taken for a path when it has a slash and
its first component exists in the root or beside the file, or when it
starts with `./`. That keeps a branch name and the like out without a
list of exceptions. A fenced code block holds an example and is skipped.

Fewer scanned files than the minimum is a failure too, so that the
check cannot pass by looking in the wrong place.
"""

import dataclasses
import pathlib
import re
import sys
from collections.abc import Iterator, Sequence

SPAN = re.compile(r"`([^`]+)`")
FENCE = re.compile(r"\s*```")
# A command, a glob, a placeholder or a URL, none of which is a path
# in the tree.
NOT_A_PATH = re.compile(r"""[\s*?<>{}$|=;()\[\]"'\\]|://""")
OUTSIDE_THE_TREE = ("/", "~", "-")
EXPLICIT = "./"


@dataclasses.dataclass(frozen=True)
class Span:
    line: int
    token: str


def instruction_files(root: pathlib.Path) -> list[pathlib.Path]:
    files = [root / "CLAUDE.md"] if (root / "CLAUDE.md").is_file() else []
    return files + sorted((root / ".claude").rglob("*.md"))


def spans(file: pathlib.Path) -> Iterator[Span]:
    """Yield each inline code span that stands outside a fence."""
    fenced = False
    for number, line in enumerate(file.read_text().splitlines(), start=1):
        if FENCE.match(line):
            fenced = not fenced
        elif not fenced:
            for match in SPAN.finditer(line):
                yield Span(number, match.group(1))


def names_missing_path(
    root: pathlib.Path, directory: pathlib.Path, token: str
) -> bool:
    """Tell if the token is a path of the tree that does not exist.

    A file may name a path from the root or from its own directory, as
    a skill does for the files beside it.
    """
    if "/" not in token or NOT_A_PATH.search(token):
        return False
    if token.startswith(OUTSIDE_THE_TREE):
        return False
    explicit = token.startswith(EXPLICIT)
    # A `#anchor` and a `:12` line suffix are not part of the path.
    name = token.removeprefix(EXPLICIT).partition("#")[0].partition(":")[0]
    first = name.partition("/")[0]
    bases = (root, directory)
    if not explicit and not any((base / first).exists() for base in bases):
        return False
    return not any((base / name).exists() for base in bases)


def main(arguments: Sequence[str]) -> int:
    root = pathlib.Path(arguments[0])
    min_files = int(arguments[1])
    files = instruction_files(root)
    if len(files) < min_files:
        print(
            f"instruction-paths: scanned {len(files)} files,"
            f" expected at least {min_files}",
            file=sys.stderr,
        )
        return 1

    failed = False
    for file in files:
        for span in spans(file):
            if names_missing_path(root, file.parent, span.token):
                where = f"{file.relative_to(root)}:{span.line}"
                print(
                    f"{where}: `{span.token}` does not exist", file=sys.stderr
                )
                failed = True
    if failed:
        return 1
    print(f"instruction-paths: {len(files)} files, every path exists")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
