---
paths:
  - "**/*.sh"
  - "**/*.bash"
---

# Shell scripts

## When to use shell

Shell is for a short tool that calls other programs and passes their
results on. Write the tool in another language when one of these is
true:

- it is longer than about 100 lines
- its control flow is not a straight line: nested loops over state,
  background jobs, polling
- it parses or builds structured data, such as JSON
- it keeps a table, a map of maps or any other data structure

Do not grow a script past this point and tidy it afterwards. Say that
the tool has outgrown shell, and move it.

## Files

- Bash is the only shell. An executable starts with `#!/bin/bash` or
  the project's equivalent, and sets its options with `set`, so that
  `bash <file>` behaves the same.
- A file that another tool wraps or sources has no interpreter line.
  It names its shell for the linter on the first line.
- File names are lowercase with underscores. A library ends in `.sh`
  and is not executable.
- The file starts with a comment that says what the script is for and
  how it is called.
- Start with `set -euo pipefail`.

## Layout

- Indent with two spaces. No tabs.
- A line is at most 80 characters. A path or a URL that cannot be
  split may be longer; put it on its own line or in a variable.
- A pipeline that fits on one line stays there. Otherwise put one
  command on a line, with the `|` at the start of each following
  line. Do the same for `&&` and `||`.
- Put `; then` and `; do` on the line of the `if`, `for` or `while`.
- In a `case`, indent the patterns by two spaces. A one-line branch
  is `pattern) command ;;`. A longer branch has the pattern, the
  commands and the `;;` on lines of their own.
- Constants come first, then every function, then `main`. No command
  stands between two functions.
- A script with a function has a `main` function at the bottom, and
  its last line is `main "$@"`.

## Names

- Functions and variables are lowercase with underscores.
- A constant and an exported variable are uppercase with underscores,
  declared at the top with `readonly` or `export`.
- A loop variable is named after what it walks: `for zone in
  "${zones[@]}"`.
- Every variable of a function is `local`. When the value comes from a
  command, declare first and assign on the next line, because `local`
  hides the exit code of the command.

## Language

- Quote every expansion: `"${name}"`, `"$(command)"`, `"$@"`. Write
  `"${name}"` with braces, and `$1`, `$?` and `$#` without.
- Use `$(command)`, never backticks.
- Use `[[ ... ]]`, never `[ ... ]` or `test`. Test a string with `-z`
  and `-n`, compare with `==`, and compare numbers with `(( ))`.
- Do arithmetic in `(( ))` and `$(( ))`, never with `let` or `expr`.
  A `(( ))` on a line of its own stops the script under `set -e` when
  its value is zero.
- Hold a list in an array, and pass it as `"${items[@]}"`. Do not
  build a command line in a string.
- Read lines with `while read` from `< <(command)` or with
  `readarray`. A `command | while read` runs in a subshell and loses
  its variables.
- Write `./*` for a file pattern, since a name can start with `-`.
- Do not use `eval`. Use a function where you want an alias.
- Use an expansion where it does the work: `"${path##*/}"`, not a
  call to `sed`.

## Commands and output

- Check what a command returns, and say what failed and what to do
  about it: `if ! mv "${source}" "${target}"; then`.
- For a pipeline, read `PIPESTATUS` at once, before any other command
  overwrites it.
- An error message goes to standard error.

## Comments

The project's rule for comments applies. A function that is not both
short and plain has one comment above it: its call form, what it does,
and why it exists. Do not add a block that lists globals, arguments
and return values.

A script passes the shell linter with no warning. A disabled warning
has a comment that says why.
