# Sandbox framework

This repository is a framework for projects that an agent works on.
It holds the bubblewrap sandbox that runs the agent, and the skills,
rules, commit lint, gate and formatter setup that every session gets.
A project imports the flake module `flakeModules.default`. This
repository imports the same module, so it is its own first user.

Read `README.md` for the overview and `docs/SANDBOX.md` for the
threat model before a change under `lib/` or `scripts/`.

## Generic text only

Everything under `doctrine/sets/`, `doctrine/lib/`, `lib/`, `scripts/`
and `prompts/` is used unchanged by every project. It must name no
project, company or product, and state no project fact: no branch
name, check command, shell name or crate name. What differs between
projects is an option in `flake-module.nix`.

All text here is written new for this repository. Do not copy from
the skills or rules of another project.

## Where to edit

| To change | Edit |
|---|---|
| An option of a project, or what the module adds to a flake | `flake-module.nix` |
| A shared skill | `doctrine/sets/core/skills/` |
| A shared rule | `doctrine/sets/<set>/rules/`, and its paths in `doctrine/sets/<set>/module.nix` |
| The gate hook | `doctrine/sets/core/hooks/` |
| The gitlint rules | `doctrine/sets/core/gitlint/` |
| The gate, the commit lint, the agent files, the two instruction checks | `doctrine/lib/` |
| The sandbox | `lib/` and `scripts/` |
| The facts and the formatters of this repository | `flake.nix` |

A new set is a directory under `doctrine/sets/` with a `module.nix`,
listed in `flakeModules` in `flake.nix`.

The skills and rules of a session are bound when the session starts.
An edit to one reaches the next session, not this one.

## Verify

```
nix fmt            # run the formatters and linters
nix run .#gate     # every check and the commit lint; must pass before a commit
```

Run the gate alone on its line. `nix run .#gate -- log <name>` prints
the log of a failed check.

A change under `lib/` or `scripts/` also needs the escape battery,
`nix run .#escape-test`, because a build cannot make a user
namespace. Ask the user to run it and put the result in the commit
body.

A new gitlint rule needs a failing message in
`doctrine/tests/gitlint/fail/`, named after the rule id. A change to
a part under `doctrine/lib/` needs a case in the test of that part
under `doctrine/tests/`.
