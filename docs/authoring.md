# Changing the framework

This page is for work inside this repository: a change to a skill, a
new rule or set, or a change to the module, the gate and the checks.
For a change to the sandbox, read `docs/SANDBOX.md` first.

## Layout

```
flake.nix                    the inputs, `lib.mkSandbox`, `flakeModules`, and this repository as its own user
flake-module.nix             the options and the outputs of a project
lib/  scripts/  prompts/     the sandbox
doctrine/lib/files.nix       the skills and rules as one store path
doctrine/lib/gitlint.{nix,sh}   the gitlint app
doctrine/lib/gate.{nix,py}   the gate app
doctrine/lib/instruction_paths.py   the instruction path check
doctrine/lib/claude_md_limit.sh     the CLAUDE.md length check
doctrine/sets/<set>/module.nix      the set as a flake-parts module
doctrine/sets/<set>/skills/<name>/SKILL.md
doctrine/sets/<set>/rules/<name>.md
doctrine/sets/<set>/hooks/<name>.py
doctrine/sets/core/gitlint/  the gitlint configuration and rules
doctrine/tests/default.nix   the tests, as flake checks
doctrine/tests/<part>/       one directory for each tested part
examples/minimal/            the smallest project
```

## The one rule for text

A file under `doctrine/sets/`, `doctrine/lib/`, `lib/`, `scripts/` or
`prompts/` is used unchanged by every project. It names no project,
company or product, and states no project fact. If a skill needs
something that differs between projects, the skill reads it from the
project facts. If a rule needs a path, the path is the option
`agent.rules.<name>.paths`.

To add a fact, add the option under `agent.facts` in
`flake-module.nix` and a line to the rule in `doctrine/lib/files.nix`.
Then add the fact to the table in `docs/usage.md`.

## Change a skill

1. Edit the file under `doctrine/sets/core/skills/`.
2. Run `nix run .#gate`.
3. Commit.

The change reaches the next session, because the sandbox binds the
skills at the start of a session. To read the files that a session
gets, run `nix build .#agent-files`.

A flake sees only files that git tracks. Run `git add` on a new file
before a build.

## Add a skill

Create `doctrine/sets/<set>/skills/<name>/SKILL.md` with a header:

```
---
name: <name>
description: What it does, and when to use it.
---
```

Then name the skill in the `module.nix` of the set, as an entry of
`agent.skills`. Add `disable-model-invocation: true` to the header of
a skill that must run only when the user asks. Files next to
`SKILL.md`, such as a `reference/` directory, go with it.

## Add a rule

Create `doctrine/sets/<set>/rules/<name>.md` with the rule text and no
header. Name it in the `module.nix` of the set:

```nix
perSystem.agent.rules.<name> = {
  source = ./rules/<name>.md;
  paths = lib.mkDefault [ "**/*.rs" ];
};
```

- `lib.mkDefault` lets a project replace the paths.
- An empty list loads the rule in each session.
- Leave `paths` out when no default can be right for each project. A
  project that imports the set must then give the paths. Do this when
  a wrong scope does harm.

The build writes the paths into the header of the rule.

## Add a set

1. Create the directory `doctrine/sets/<name>/` with a `module.nix`.
2. Add the module to `flakeModules` in `flake.nix`.
3. Add the set to the table in `docs/usage.md`.

A set can set each option that a project can set: skills, rules,
hooks, packages, hosts for the sandbox, checks and formatters.

## Add a hook

Create `doctrine/sets/<set>/hooks/<name>.py` and name the hook in the
`module.nix` of the set:

```nix
perSystem =
  { pkgs, ... }:
  {
    agent.hooks.<name> = {
      event = "PreToolUse";
      matcher = "Bash";
      command = "${lib.getExe pkgs.python3} ${./hooks/<name>.py}";
    };
  };
```

The agent starts a hook with no dev shell, so the command names each
program by its store path. A Python hook uses the standard library
only.

## Change the gate or its hook

The gate is `doctrine/lib/gate.py`. `doctrine/tests/gate/test_gate.py`
runs it on a scratch repository with `doctrine/tests/gate/nix_stub.py`
in place of `nix`, so a new behaviour needs a case there.
`doctrine/tests/gate/test_builds.py` tests how the gate reads the log
of a build, with no build.

The hook is `doctrine/sets/core/hooks/gate_invocation.py`. It splits
the command into its simple commands as a shell does, and refuses a
gate that does not stand alone in an approved form.
`doctrine/tests/hook/test_hook.py` holds two lists, the commands that
must pass and the commands that must be refused. Add one to each list
with a change to the hook. If the gate gets a new form, add it to the
hook, to the rule in `doctrine/sets/core/rules/doctrine.md` and to
`docs/usage.md`.

## Change the gitlint rules

The rules are in `doctrine/sets/core/gitlint/`. Each rule needs a
message under `doctrine/tests/gitlint/fail/` that it must reject,
named `<rule id>-<what it shows>.txt`. A custom rule with no such
message fails the `gitlint-rules` check, and so does a message that
stops raising its rule. Add a message under
`doctrine/tests/gitlint/pass/` if a rule can reject something it must
accept.

## Tests

| Check | What it runs |
|---|---|
| `gitlint-rules` | Each message under `doctrine/tests/gitlint/` against the rules. |
| `gitlint-app` | The gitlint app on a scratch repository, with each source of the review base. |
| `instruction-checks` | The path and length checks on fixtures that must pass and must fail. |
| `files` | The build of the skills and rules from fixtures. |
| `gate` | The gate on a scratch repository. |
| `hook` | The hook on commands it must pass and refuse. |
| `agent-*`, `claude-settings` | The sandbox with the options of this repository. |
| `full-*` | The sandbox with each parameter set. |
| `example-*` | Each check of `examples/minimal/`, against this tree. |
| `agent-files`, `instruction-paths`, `claude-md-limit` | This repository as a user of its own module. |
| `treefmt` | Each nix, shell and Python file: `nixfmt`, `shellcheck`, and the format and the lint rules of `ruff.toml`. |
| `mypy` | The strict type check of each Python file under `doctrine/`. |
| `pyflakes` | The two Python programs of the sandbox. |

`nix run .#gate` builds all of them. A change to a part under
`doctrine/lib/` comes with a case in the test of that part.
