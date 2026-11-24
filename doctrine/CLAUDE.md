# Shared agent doctrine

This repository holds the skills, rules, gitlint rules and checks that
several projects share. A project imports the flake, calls
`mkDoctrine` and syncs the files into its own checkout. Read
`README.md` for the overview, `docs/usage.md` for the project side
and `docs/authoring.md` before changing anything under `sets/`.

## Generic text only

Everything under `sets/`, `lib/` and `templates/` is used unchanged by
every project. It must name no project, company or product, and state
no project fact: no branch name, check command, shell name or crate
name. What differs between projects is read from `.claude/project.md`
or passed to `mkDoctrine`.

All text here is written new for this repository. Do not copy from
another project's skills or rules.

## Where to edit

| To change | Edit | Not |
|---|---|---|
| A skill | `sets/core/skills/` | `.claude/skills/` |
| The gitlint rules | `sets/core/gitlint/` | `.gitlint`, `.gitlint-rules/` |
| The gate hook | `sets/core/hooks/` | `.claude/hooks/` |
| A rule | `sets/<set>/rules/` | `.claude/rules/` |
| The sync, the gate, the checks, `mkDoctrine` | `lib/` | |
| This repository's own facts | `.claude/project.md` | |

The files under `.claude/skills/`, `.gitlint` and `.gitlint-rules/`
are synced copies. After an edit under `sets/`, run
`nix run .#sync-doctrine` and commit the source and the copy together.
The sync stops on a copy edited by hand.

## Verify

```
nix fmt                # run the formatters and linters
nix run .#gate         # every check and the commit lint; must pass before a commit
```

The gate is the only way to run the checks here: no `nix flake check`,
and nothing piped or cut down. Run it alone on its line;
`nix run .#gate -- log <name>` prints the log of a failed check.

A new gitlint rule needs a failing message in `tests/gitlint/fail/`,
named after the rule id. A change to the sync or a check needs a case
in the test of that part under `tests/`.
