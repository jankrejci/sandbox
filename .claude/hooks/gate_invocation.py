"""Hold a gate command to its approved forms.

Usage: python3 gate_invocation.py <tool-call.json

The agent runs this before every shell command, with the tool call as
JSON on standard input. Exit 2 refuses the command and shows the
message to the agent. The gate prints its own progress and keeps its
own logs, so a gate that is piped, chained or cut down gives a result
that is not the gate's.

This holds the spellings an agent writes directly and is not a
sandbox: a gate inside `bash -c`, `eval` or a script file is not seen.
"""

import dataclasses
import json
import re
import sys

REFUSED = 2

APPROVED = re.compile(
    r"nix run \.#gate( -- (status|log [A-Za-z0-9._/+-]+))?( 2>&1)?"
)
GATE_REFERENCE = re.compile(r"\S*#gate")
# A run of characters that mean nothing to the shell outside quotes.
PLAIN = re.compile(r"[^\s\\'\"$`#;&|()<>]+")
PLAIN_IN_DOUBLE = re.compile(r"[^\"\\$]+")
OPERATOR = re.compile(r"&&|\|\||;;|\|&|[;&|]")
REDIRECT = re.compile(r"&>>?|[<>]+[&|]?")
HEREDOC = re.compile(
    r"<<(?P<tabs>-?)[ \t]*"
    r"(?:'(?P<single>[^']*)'|\"(?P<double>[^\"]*)\""
    r"|\\?(?P<bare>[^\s;&|()<>]+))"
)
ANSI_QUOTE_END = re.compile(r"(?:[^'\\]|\\.)*'", re.DOTALL)

# The words that open and close a compound command.
OPENERS = frozenset({"if", "while", "until", "for", "case", "select", "{"})
CLOSERS = frozenset({"fi", "done", "esac", "}"})
# After one of these the gate no longer runs where the agent started,
# or no longer writes where the agent reads.
MOVERS = frozenset({"cd", "pushd", "popd", "exec"})
# An operator after which the next line is still the same command.
CONTINUING = frozenset({"&&", "||", "|", "|&"})
ALONE = frozenset({"", "\n"})

FORMS = """
Run the gate in one of these forms, alone on its line:

  nix run .#gate
  nix run .#gate -- status
  nix run .#gate -- log <name>

`2>&1` may follow. Nothing else may: no pipe, no `&&`, no `cd`
before it, no option, no wrapper and no redirect to a file. The gate
prints its own progress and keeps the logs itself, so there is nothing
to cut down. When a run is slow, start it in the background and read
it with `status`.
"""


@dataclasses.dataclass(frozen=True)
class Command:
    """One simple command of a script, and what stands around it."""

    words: list[str]
    text: str
    line: str
    before: str
    after: str
    depth: int


@dataclasses.dataclass(frozen=True)
class Heredoc:
    delimiter: str
    strips_tabs: bool


@dataclasses.dataclass
class Frame:
    """The command being read at one level of nesting."""

    words: list[str] = dataclasses.field(default_factory=list)
    word: list[str] | None = None
    in_double_quotes: bool = False
    first_word_quoted: bool = False
    start: int | None = None
    end: int = 0
    before: str = ""


class Lexer:
    """Split a shell script into its simple commands.

    A gate named in a quoted argument, a comment or a here-document is
    text and must pass, so the hook has to know where a command starts.
    """

    def __init__(self, source: str) -> None:
        self.source = source
        self.position = 0
        self.frames = [Frame()]
        self.compound = 0
        self.heredocs: list[Heredoc] = []
        self.commands: list[Command] = []

    def commands_of(self) -> list[Command]:
        while self.position < len(self.source):
            frame = self.frames[-1]
            if frame.in_double_quotes:
                self.read_in_double_quotes(frame)
            else:
                self.read_in_command(frame)
        while self.frames:
            self.end_command("")
            self.frames.pop()
        return self.commands

    def add(self, frame: Frame, text: str, length: int) -> None:
        """Take `length` characters of the source into the current word."""
        if frame.word is None:
            frame.word = []
            if frame.start is None:
                frame.start = self.position
        frame.word.append(text)
        self.position += length
        frame.end = self.position

    def quote(self, frame: Frame, text: str, length: int) -> None:
        if frame.start is None:
            frame.first_word_quoted = True
        self.add(frame, text, length)

    def end_word(self, frame: Frame) -> None:
        if frame.word is not None:
            frame.words.append("".join(frame.word))
            frame.word = None

    def end_command(self, operator: str) -> None:
        frame = self.frames[-1]
        self.end_word(frame)
        if frame.start is None:
            if not (operator == "\n" and frame.before in CONTINUING):
                frame.before = operator
            return
        depth = len(self.frames) - 1 + self.compound
        self.commands.append(
            Command(
                words=frame.words,
                text=self.source[frame.start : frame.end],
                line=self.line_at(frame.start),
                before=frame.before,
                after=operator,
                depth=depth,
            )
        )
        first = frame.words[0] if frame.words else ""
        if not frame.first_word_quoted:
            if first in OPENERS:
                self.compound += 1
            elif first in CLOSERS:
                self.compound = max(0, self.compound - 1)
        self.frames[-1] = Frame(before=operator)

    def line_at(self, position: int) -> str:
        begin = self.source.rfind("\n", 0, position) + 1
        end = self.source.find("\n", position)
        return self.source[begin : end if end >= 0 else len(self.source)]

    def startswith(self, text: str) -> bool:
        return self.source.startswith(text, self.position)

    def read_in_command(self, frame: Frame) -> None:
        plain = PLAIN.match(self.source, self.position)
        if plain:
            self.add(frame, plain.group(), len(plain.group()))
            return
        character = self.source[self.position]
        if character == "\n":
            self.end_command("\n")
            self.position += 1
            self.skip_heredocs()
        elif character.isspace() or character == "`":
            # A backtick starts a command, but the hook only needs the
            # words apart: the gate behind one is then never alone.
            self.end_word(frame)
            self.position += 1
        elif character == "#":
            self.read_hash(frame)
        elif character in "\\'\"$":
            self.read_quoting(frame, character)
        elif character == "(":
            self.position += 1
            self.frames.append(Frame(before="("))
        elif character == ")":
            self.close_parenthesis()
        else:
            self.read_operator(frame)

    def read_hash(self, frame: Frame) -> None:
        if frame.word is not None:
            self.add(frame, "#", 1)
            return
        end = self.source.find("\n", self.position)
        self.position = end if end >= 0 else len(self.source)

    def read_quoting(self, frame: Frame, character: str) -> None:
        if character == "\\":
            self.read_backslash(frame)
        elif character == "'":
            end = self.source.find("'", self.position + 1)
            end = end if end >= 0 else len(self.source)
            text = self.source[self.position + 1 : end]
            self.quote(frame, text, end + 1 - self.position)
        elif character == '"':
            self.quote(frame, "", 1)
            frame.in_double_quotes = True
        else:
            self.read_dollar(frame)

    def read_backslash(self, frame: Frame) -> None:
        escaped = self.source[self.position + 1 : self.position + 2]
        if escaped == "\n":
            # The line goes on in the next one.
            self.position += 2
        else:
            self.quote(frame, escaped, 2)

    def read_dollar(self, frame: Frame) -> None:
        if self.startswith("$'"):
            end = ANSI_QUOTE_END.match(self.source, self.position + 2)
            stop = end.end() if end else len(self.source)
            text = self.source[self.position + 2 : stop - 1]
            self.quote(frame, text, stop - self.position)
        elif self.startswith("$(("):
            self.add(frame, "", self.arithmetic_length())
        elif self.startswith("$("):
            self.add(frame, "", 2)
            self.frames.append(Frame(before="("))
        else:
            self.add(frame, "$", 1)

    def arithmetic_length(self) -> int:
        """Measure a `$(( ))`, whose `<<` is a shift and no here-document."""
        depth = 0
        for index in range(self.position + 1, len(self.source)):
            character = self.source[index]
            if character == "(":
                depth += 1
            elif character == ")":
                depth -= 1
                if depth == 0:
                    return index + 1 - self.position
        return len(self.source) - self.position

    def close_parenthesis(self) -> None:
        self.end_command(")")
        self.position += 1
        if len(self.frames) > 1:
            self.frames.pop()
            self.frames[-1].end = self.position

    def read_operator(self, frame: Frame) -> None:
        heredoc = HEREDOC.match(self.source, self.position)
        if heredoc and not self.startswith("<<<"):
            delimiter = (
                heredoc["single"] or heredoc["double"] or heredoc["bare"] or ""
            )
            self.heredocs.append(Heredoc(delimiter, bool(heredoc["tabs"])))
            self.end_word(frame)
            self.add(frame, "", len(heredoc.group()))
            self.end_word(frame)
            return
        if self.startswith("<(") or self.startswith(">("):
            self.add(frame, "", 2)
            self.frames.append(Frame(before="("))
            return
        redirect = REDIRECT.match(self.source, self.position)
        if redirect:
            self.end_word(frame)
            self.add(frame, redirect.group(), len(redirect.group()))
            return
        operator = OPERATOR.match(self.source, self.position)
        text = operator.group() if operator else self.source[self.position]
        self.end_command(text)
        self.position += len(text)

    def skip_heredocs(self) -> None:
        """Pass the bodies that begin on this line: they are text."""
        for heredoc in self.heredocs:
            while self.position < len(self.source):
                end = self.source.find("\n", self.position)
                end = end if end >= 0 else len(self.source)
                line = self.source[self.position : end]
                self.position = min(end + 1, len(self.source))
                if heredoc.strips_tabs:
                    line = line.lstrip("\t")
                if line == heredoc.delimiter:
                    break
        self.heredocs = []

    def read_in_double_quotes(self, frame: Frame) -> None:
        plain = PLAIN_IN_DOUBLE.match(self.source, self.position)
        if plain:
            self.add(frame, plain.group(), len(plain.group()))
        elif self.startswith('"'):
            self.add(frame, "", 1)
            frame.in_double_quotes = False
        elif self.startswith("\\"):
            escaped = self.source[self.position + 1 : self.position + 2]
            self.add(frame, escaped, 2)
        elif self.startswith("$(("):
            self.add(frame, "", self.arithmetic_length())
        elif self.startswith("$("):
            self.add(frame, "", 2)
            self.frames.append(Frame(before="("))
        else:
            self.add(frame, "$", 1)


def runs_gate(words: list[str]) -> bool:
    """Tell if the words hold `nix`, `run` and a gate reference in turn.

    The words may stand anywhere in the command, so that a wrapper, an
    option or a variable in front hides nothing.
    """
    wanted = ["nix", "run"]
    for word in words:
        if wanted:
            if word == wanted[0]:
                wanted.pop(0)
        elif GATE_REFERENCE.fullmatch(word):
            return True
    return False


def refused_line(script: str) -> str | None:
    """Find the first line that runs the gate in a form that is not approved."""
    moved = False
    for command in Lexer(script).commands_of():
        if runs_gate(command.words):
            alone = (
                command.depth == 0
                and command.before in ALONE
                and command.after in ALONE
            )
            if moved or not alone or not APPROVED.fullmatch(command.text):
                return command.line
        if command.words and command.words[0] in MOVERS:
            moved = True
    return None


def script_of(tool_call: str) -> str:
    """Read the shell command out of the tool call, or nothing."""
    try:
        call: object = json.loads(tool_call)
    except json.JSONDecodeError:
        return ""
    tool_input = call.get("tool_input") if isinstance(call, dict) else None
    script = tool_input.get("command") if isinstance(tool_input, dict) else None
    return script if isinstance(script, str) else ""


def main() -> int:
    script = script_of(sys.stdin.read())
    if "#gate" not in script.replace('"', "").replace("'", ""):
        return 0
    line = refused_line(script)
    if line is None:
        return 0
    print(f"gate-invocation: refused: {line.strip()}", file=sys.stderr)
    print(FORMS, file=sys.stderr, end="")
    return REFUSED


if __name__ == "__main__":
    sys.exit(main())
