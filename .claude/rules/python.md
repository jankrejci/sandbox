---
paths:
  - "**/*.py"
---

# Python

The formatter, the linter and the type checker of the project decide
layout and catch most of what follows. Code passes all three with no
warning, the type checker in its strict mode. A warning is silenced on
its line, by its name, with the reason.

## Types

- Annotate every parameter and every return value. Annotate a
  variable when the checker cannot infer it.
- Write `X | None`, with `None` last, and the built-in generics
  `list[int]` and `dict[str, int]`. Take the abstract types from
  `collections.abc`.
- A parameter takes the widest type that works: `Iterable`,
  `Sequence`, `Mapping`. A return value has its concrete type: `list`,
  `dict`.
- Give a generic its parameters: `Sequence[int]`, not `Sequence`.
- A value that can be anything is `object`. `Any` is for a type that
  cannot be written, and says why.
- Do not return a union of types. The caller then has to test the
  type. Return one type, or raise. `X | None` is right when no value
  is a normal answer.
- A record is a dataclass, frozen unless it changes. A fixed set of
  values is an enum. Do not pass a `dict` or a tuple where the fields
  have names.
- A path is a `pathlib.Path`, not a string.
- Name a long type with an alias in `CapWords`.

## Functions and classes

- A function does one thing. Past about 40 lines, look for the part
  that has a name.
- Do not use a mutable value as a default. Use `None` and make the
  value in the body.
- Do not nest a function to hide it. Give a module-level function a
  leading underscore. Nest only to close over a local value.
- Make an attribute public when a getter and a setter only read and
  write it. Use a property for a small computation.
- Write a module-level function where a static method fits. Use a
  class method for a named constructor.
- Keep no state that changes at module level. A constant is in
  capitals and stays.
- Do not use metaclasses, import tricks, `__del__` or attribute
  lookup by string to save lines.

## Control flow

- A comprehension has one `for` and at most one `if`. Past that,
  write the loop.
- Test a sequence with `if items:`, and `None` with `is None`. Do not
  compare with `True`, `False` or `len(...) == 0`.
- Walk a container itself: `for key in table:`, `for line in file:`.
- A conditional expression fits on one line. Otherwise write the `if`.

## Errors

- Raise a built-in exception where one fits, `ValueError` for a bad
  argument. An exception of your own ends in `Error`.
- Catch the narrowest exception, around the fewest lines. Catch
  `Exception` only to raise again or at the top of a thread.
- Do not use `assert` to check an argument. The program must be right
  with every `assert` removed.
- A message names the condition and shows the value:
  `raise ValueError(f"Not a port: {port=}")`.
- Open a file, a socket or a process in a `with` block.

## Imports and names

- Import a module, not the names in it, except from `typing` and
  `collections.abc`. No relative import.
- Imports stand at the top in three groups: the standard library,
  other packages, this project.
- Modules, functions and variables are `lower_with_under`, classes
  are `CapWords`, constants are `CAPS_WITH_UNDER`. One leading
  underscore marks what is internal.
- A name says what the value is, not its type. One letter is for a
  counter and for the `e` of an `except`.

## Layout of a file

- A program has a `main()` and ends with
  `if __name__ == "__main__":`. Nothing else runs on import.
- Build a string with an f-string, and many parts with `"".join`.
  A log call takes the pattern and the values apart, so that the
  pattern stays searchable.

## Docstrings

The project's rule for comments applies. A docstring is one line that
says what the item does, and a second paragraph only for why it
exists or what the caller must know. The types are in the signature,
so do not repeat them. Describe an argument only when its name and
type do not say what it means. A test has no docstring.
