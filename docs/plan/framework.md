# Plan: one flake module for the sandbox, the skills and the checks

This repository is a framework for a project that an agent works on.
A project imports one flake module and gets the sandbox, the shared
skills and rules, the commit lint, the gate and the formatters. This
repository imports the same module and is its own first user.

This plan replaces `doctrine/docs/plan/shared-doctrine.md` and step 5
of `docs/plan/extraction.md`. The plan for coverage is in the branch
`jkr/checks` and is not started.

Delete this file when the work lands.

## Decisions

- **One repository.** The sandbox, the skills and the checks live
  here. A project has one pin, and a change that crosses two parts is
  one commit.
- **A flake-parts module.** A project imports `flakeModules.default`
  and sets options. No function of this repository stands in the
  flake of the project, and no output is merged by hand.
- **Every addition is a module.** A shared set such as `python` is a
  module, and the additions of a project are a module of the same
  shape. A module can add skills, rules, hooks, checks, gate steps,
  formatters, packages and hosts for the sandbox.
- **No copies.** Nothing shared is written into a project. The sync,
  the manifest `.claude/doctrine.lock` and the check `doctrine-drift`
  are removed.
- **The dev shell is the entry point.** The shell holds the agent,
  the gate, the commit lint and the formatter as commands.
- **The agent starts in the sandbox.** The `claude` command of the
  shell is the sandbox launcher. The launcher binds the shared
  skills, rules and hooks into the session.
- **The project facts are options.** The review base, the title
  prefixes and the other facts move from `.claude/project.md` into
  the flake. A missing fact stops the evaluation, and the message
  names the option.
- **The formatters use the module of `treefmt-nix`.** A project sets
  `treefmt.programs` as upstream documents it. `mkChecks` is not
  needed for this and is not imported.
- **No settings file on the host.** The user and the limits of the
  sandbox are options of the flake, and the overlay file is removed.
  The host holds only the tokens and the state, under the name of the
  project. A project must set `agent.name`.
- **The onboarding is an app.** It makes each change to the host. The
  agents run it first, and the escape battery only checks for it. The
  flag `--cleanup` removes what it made.
- **Each working tree, by an option.** `agent.sandbox.worktrees` binds
  each working tree of the repository into a session, which edits and
  commits in each. A session cannot add a working tree.
- **A second checkout, by a launcher flag.** `--with <path>` binds a
  worktree of this repository into a session of a project. This
  reverses the earlier decision that the sandbox binds one checkout.

## What a project writes

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    sandbox.url = "github:jankrejci/sandbox";
  };

  outputs =
    inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        inputs.sandbox.flakeModules.default
        inputs.sandbox.flakeModules.python
        ./nix/agent.nix # the additions of the project
      ];
      systems = [ "x86_64-linux" ];

      perSystem = {
        agent = {
          name = "my-project";
          facts = {
            reviewBase = "origin/main";
            titlePrefixes = [ "firmware" "pcb" "flake" "docs" ];
          };
          sandbox.allowedHosts = [ "api.github.com" ];
        };
        treefmt.programs.nixfmt.enable = true;
      };
    };
}
```

The project keeps its own `CLAUDE.md`. The project can also keep
skills and rules under `.claude/`, and the agent reads them as before.
No file of the framework is in the project.

## Options

All options are in `perSystem`.

| Option | Meaning |
|---|---|
| `agent.name` | The name of the project, and the prefix of the host paths of the sandbox. Required. |
| `agent.facts.reviewBase` | The branch that a topic branch is reviewed against. Required. |
| `agent.facts.titlePrefixes` | The areas that a commit title can start with. Required. |
| `agent.facts.absorb` | The command for `git absorb`. The default is `git absorb`. |
| `agent.facts.architectureDocs` | The directory of design documents, or `null`. |
| `agent.skills.<name>` | The directory of one skill. |
| `agent.rules.<name>.source` | The file of one rule. |
| `agent.rules.<name>.paths` | The globs that the rule applies to. An empty list loads the rule everywhere. Required. |
| `agent.hooks.<name>` | One hook: `event`, `matcher` and `command`. |
| `agent.packages` | Packages for the dev shell and for the path of a session. |
| `agent.sandbox.*` | The parameters of `mkSandbox`, such as `allowedHosts` and `credentials`. Lists from several modules join. |
| `gate.steps.<name>` | A shell command that the gate runs after the checks. |
| `gate.nixArguments` | Arguments for each nix command of a gate run. |
| `treefmt.*` | The options of the `treefmt-nix` module. |

A module of a project adds a check as `checks.<name>`, the standard
flake-parts option. The gate builds each check of the flake.

## What the module adds to the outputs

| Output | Content |
|---|---|
| `apps.claude`, `apps.codex` | The agent in the sandbox, with the skills, rules and hooks. |
| `apps.onboarding` | Each change to the host that a session needs. The agents run it first. |
| `apps.escape-test` | The escape battery in the same sandbox. It does not change the host. |
| `apps.gate` | Each check and the commit lint in one run. |
| `apps.gitlint` | The commit lint alone. |
| `checks` | The sandbox checks, `instruction-paths`, `claude-md-limit` and `treefmt`. |
| `formatter` | The program behind `nix fmt`. |
| `devShells.agent` | The apps as commands, and `agent.packages`. |
| `devShells.default` | The same shell, as a default that a project can replace. |
| `packages.agent-files` | The tree of skills and rules, to read what a session gets. |

A project with its own dev shell writes
`inputsFrom = [ config.devShells.agent ]`.

`lib.mkSandbox` stays an output. A project without flake-parts can
call it and gets the sandbox alone.

## How each part reaches the agent

The module builds one store path, the agent files. The store path
holds a directory `skills` and a directory `rules`. Each rule has its
paths in its header. The facts are one rule with no paths.

| Part | How |
|---|---|
| Skills | The sandbox binds `skills` of the store path over `skills` of the agent state, read-only. |
| Rules and facts | The sandbox binds `rules` in the same way. |
| Hooks | The launcher passes `--settings`. The entries of the hooks join that value, and each command is a store path. |
| gitlint files | The `gitlint` app passes the store paths of the configuration and of the rules. |
| Review base | The `gitlint` app gets the fact as its default. |

Claude Code reads `skills` and `rules` of its state directory in each
session. Guarantee 6 of the sandbox makes both read-only. The
directory `rules` joins the read-only list, which did not name it.

A skill or a rule that the operator placed in the agent state by hand
is hidden while the bind is in place.

## A change to the framework from a session in a project

`claude --with <path>` starts a session with a second checkout. The
path is a worktree of this repository.

- The launcher binds the worktree read-write. The git files of the
  worktree get the same protection as the git files of the project.
- The launcher sets a variable that names the worktree. The gate and
  the dev shell of the project then use the worktree in place of the
  pin, with `--override-input`.
- A changed check is live at the next gate run. A changed skill or
  rule is live in the next session, because the bind is made at the
  start.
- Without the flag, a session sees one checkout and uses the pin.

The change reaches other machines by a commit in this repository and
a new pin in the project, as before.

## Layout

```
flake.nix                    # flake-parts, this repository as its own user
flake-module.nix             # the options and the outputs of a project
lib/  scripts/  prompts/     # the sandbox, as now
doctrine/lib/                # the agent files, the gate, the commit lint
doctrine/sets/<set>/         # skills, rules, hooks, gitlint files
doctrine/sets/<set>/module.nix   # the set as a module
doctrine/tests/
examples/minimal/            # a flake that imports the module
docs/
```

The sandbox files move under `sandbox/` in a later commit that only
moves files.

## What is removed

- `doctrine/flake.nix` and its lock. The repository has one flake.
- `doctrine/lib/sync.py`, `doctrine/lib/render.sh`, the app
  `sync-doctrine`, the checks `doctrine-drift` and `doctrine-setup`.
- `doctrine/templates/project.md` and each `set.nix`.
- The synced copies under `doctrine/`: `.claude/`, `.gitlint` and
  `.gitlint-rules/`.
- The skill `update-doctrine` in its present form.
- The lines about copies and the sync in the rule `doctrine`.

## Steps

Each step leaves the gate green.

1. **The module and the agent files.** Done. `flake-module.nix`, a
   module for each set and the build of the agent files. The sync is
   removed. The skills read the facts from the rule.
2. **The bind.** Done. `mkSandbox` takes the agent files and the hook
   entries for Claude Code. The sandbox binds the two directories.
   The hardening check asserts the binds. The escape battery did not
   run after this change.
3. **This repository as a user.** Done. The root flake imports the
   module. The formatters run on the whole tree, except the two
   Python programs of the sandbox.
4. **The dev shell and the example.** Done.
5. **Documents.** Done for `README.md`, `docs/usage.md` and
   `docs/authoring.md`.
6. **A first session.** Start `claude` from the shell here. Run the
   escape battery. Settle the first item of "Not verified".
7. **`--with`.** Bind a second checkout, and run the escape battery
   with the flag. Rewrite the skill `update-doctrine` for the flag.
8. **Move the sandbox files** under `sandbox/`. Bring the two Python
   programs of the sandbox under `ruff` and `mypy`.
9. **Consume from vetroplach.** Remove its copies of the skills and
   of the gitlint files. Run the escape battery and one supervised
   session there.
10. **Later:** the scheduled update job, the sets `rust`, `nix`,
    `firmware` and `pcb`, coverage, and Codex.

## Open

- **A session outside the sandbox.** A plain start of the agent gets
  no shared skills. It is not decided if the framework offers a
  command for this. Such a session cannot load a rule that has paths.
- **Codex.** Codex needs the skills in its own state directory. The
  name of that directory is not checked.
- **A private remote.** Each project needs read access to this
  repository while it is not public. The licence is still open.

## Not verified

- A rule with paths in the state directory of the agent. If Claude
  Code does not match its globs against the files of the project, the
  sandbox binds those rules onto `.claude/rules/` of the checkout
  inside the namespace.
- A hook in `--settings` ran in a session outside the sandbox. It did
  not run in a sandbox session yet.
- The gate inside a sandbox session on a large build.
