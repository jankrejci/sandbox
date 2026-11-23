# Changing the doctrine

This page is for work inside this repository: changing a skill,
adding a rule or a set, or changing the sync and the checks.

## Layout

```
flake.nix                 the tools of `nix fmt`, and this repository as its own consumer
lib/default.nix           mkDoctrine
lib/render.sh             copies one set into the tree the sync installs
lib/sync.py               the sync app, the drift check and the setup check
lib/gitlint.{nix,sh}      the gitlint app
lib/gate.{nix,py}         the gate app
lib/instruction_paths.py  the instruction path check
lib/claude_md_limit.sh    the CLAUDE.md length check
sets/<set>/skills/<name>/SKILL.md
sets/<set>/rules/<name>.md
sets/<set>/hooks/<name>.py   or <name>.sh
sets/<set>/gitlint/       files that go to a project's root
sets/<set>/set.nix        the scope of the set's rules, and its hooks
templates/project.md      the project facts template
examples/minimal/         the smallest consuming flake
tests/default.nix         the tests, as flake checks
tests/<part>/             one directory per tested part
```

## The one rule for text

A file under `sets/`, `lib/` or `templates/` is used unchanged by
every project. It names no project, company or product, and states no
project fact. When a skill needs something that differs between
projects, it reads the fact from `.claude/project.md`. When a rule
needs a path, the path comes from the `sets` argument.

If a new fact is needed, add it in two places: the template and the
fact table in `docs/usage.md`. The setup check reads the names of
the facts from the template.

## Change a skill

1. Edit the file under `sets/core/skills/`.
2. Run `nix run .#sync-doctrine`. This repository uses its own
   doctrine, so the copy under `.claude/skills/` must follow.
3. Run `nix run .#gate`.
4. Commit the source and the copy together.

Do not edit the copy. The sync stops on a hand-edited copy and names
it.

A flake sees only files git tracks. Run `git add` on a new file before
the sync, or the sync will not find it.

A backticked path in a skill is checked in every project that syncs
it. Name only paths that exist in every project, such as
`.claude/project.md`.

## Add a skill

Create `sets/<set>/skills/<name>/SKILL.md` with a header:

```
---
name: <name>
description: What it does, and when to use it.
---
```

Add `disable-model-invocation: true` for a skill that must run only
when the user asks. Files next to `SKILL.md`, such as a `reference/`
directory, are synced with it.

## Add a rule

Create `sets/<set>/rules/<name>.md` with the rule text and no header.
The header that scopes a rule to paths is written by `mkDoctrine`
from the project's `sets.<set>.paths`, or from the set's default.

A rule in a set with no scope loads in every session. Such a rule may
carry its own header.

## Add a set

Create the directory `sets/<name>/` and, for a set whose rules apply
to some paths only, a `set.nix`:

```nix
{
  # The default globs, used when a project gives no paths.
  paths = [ "**/*.rs" ];
}
```

or, when no default can be right for every project:

```nix
{
  requirePaths = true;
}
```

Use `requirePaths` when a wrong scope would do harm, as with rules
for one kind of code in a language the project also uses elsewhere.

Two sets must not provide the same file. The build of the tree fails
when they do.

## Add a hook

Create `sets/<set>/hooks/<name>.py` and name the hook in the
`set.nix` of the set, with the event and the matcher it runs on:

```nix
{
  hooks."<name>.py" = {
    event = "PreToolUse";
    matcher = "Bash";
  };
}
```

The settings that the sync writes for a new project get one entry
for each hook, and the setup check fails in a project whose settings
do not run it. The entry runs a `.py` file with the Python of the
project's `pkgs`, by its path in the nix store, and a `.sh` file with
`bash`. A Python hook uses the standard library only.

## Change the gate or its hook

The gate is `lib/gate.py`. `tests/gate/test_gate.py` runs it on a
scratch repository with `tests/gate/nix_stub.py` standing in for
`nix`, so a new behaviour needs a case there.
`tests/gate/test_builds.py` tests how the gate reads the log of a
build, with no build.

The hook is `sets/core/hooks/gate_invocation.py`. It splits the
command into its simple commands as a shell would, and refuses a gate
that does not stand alone in an approved form.
`tests/hook/test_hook.py` holds two lists, the commands that must pass and the
commands that must be refused. Add one to each list with a change to
the hook. When the gate gets a new form, add it to the hook, to
the rule in `sets/core/rules/doctrine.md` and to `docs/usage.md`.

## Change the gitlint rules

The rules are in `sets/core/gitlint/`. Each rule needs a message
under `tests/gitlint/fail/` that it must reject, named
`<rule id>-<what it shows>.txt`. A custom rule with no such message
fails the `gitlint-rules` check, and so does a message that stops
raising its rule. Add a message under `tests/gitlint/pass/` when a
rule could reject something it must accept.

## Tests

| Check | What it runs |
|---|---|
| `gitlint-rules` | Every message under `tests/gitlint/` against the rules. |
| `gitlint-app` | The gitlint app on a scratch repository, with each source of the review base. |
| `instruction-checks` | The path and length checks on fixtures that must pass and must fail. |
| `doctrine-sync` | The sync, the drift check and the setup check on scratch projects with the fixture sets in `tests/doctrine/sets/`. |
| `gate` | The gate on a scratch repository. |
| `hook` | The hook on commands it must pass and refuse. |
| `example` | The sync on a copy of `examples/minimal/`, through that flake's own outputs. |
| `doctrine-drift`, `doctrine-setup`, `instruction-paths`, `claude-md-limit` | This repository as a consumer of itself. |
| `treefmt` | Every nix, shell and Python file: `nixfmt`, `shellcheck`, and the format and the lint rules of `ruff.toml`. The check comes from the `checks` repository. |
| `mypy` | The strict type check of every Python file under `lib/` and `tests/`. |

`nix run .#gate` builds all of them. A change to `lib/` comes with a
case in the matching test.
