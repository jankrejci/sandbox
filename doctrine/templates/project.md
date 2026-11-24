# Project facts

The shared skills read this file before they do anything else. It holds
what differs between projects, so the skills themselves stay the same
everywhere. Keep each fact on its own line in the form below, and
replace each `<fill in>` with a value in backticks. A fact that does
not apply is written as `none`, and a skill then says which step it
skipped. The setup check fails while a `<fill in>` is left.

- Review base: <fill in>
- Git absorb: <fill in>
- Title prefixes: <fill in>
- Architecture docs: <fill in>

## Notes

- **Review base** is the branch a topic branch is reviewed and rebased
  against, in the form `<remote>/<branch>`. One branch can override
  it with `git config branch.<name>.reviewBase <ref>`.
- **Git absorb** is how to run `git absorb` here, with the shell
  wrapper if the project needs one. Without a wrapper it is
  `git absorb`.
- **Title prefixes** are the areas a commit title may start with,
  each in backticks, with commas between them. Add one when a commit
  touches an area that has none.
- **Architecture docs** is the directory of design documents a review
  checks a branch against, or `none`.
