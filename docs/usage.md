# Using the framework in a project

A project imports one flake module. The module adds the sandbox for
the agent, the shared skills and rules, the commit lint, the gate,
the formatter and a dev shell. No file of the framework is written
into the project.

## Set up

1. Make the project a flake that uses `flake-parts`, and import the
   module:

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
         imports = [ inputs.sandbox.flakeModules.default ];
         systems = [ "x86_64-linux" ];

         perSystem = {
           agent = {
             name = "my-project";
             facts = {
               reviewBase = "origin/main";
               titlePrefixes = [ "docs" "flake" ];
             };
           };
           treefmt.programs.nixfmt.enable = true;
         };
       };
   }
   ```

2. Write a `CLAUDE.md` for the project. The check `instruction-paths`
   fails without one.
3. Enter the dev shell with `nix develop`.
4. Start the agent with `claude`. The first start runs the onboarding,
   which asks for the tokens
   of the sandbox. `docs/SANDBOX.md` describes it.

[`examples/minimal`](../examples/minimal/flake.nix) is the smallest
project.

## What the module adds

| Output | Content |
|---|---|
| `apps.claude`, `apps.codex` | The agent in the sandbox. |
| `apps.onboarding` | Each change to the host that a session needs. The agents run it first. |
| `apps.escape-test` | The escape battery in the same sandbox. It does not change the host. |
| `apps.gate` | Each check and the commit lint in one run. |
| `apps.gitlint` | The commit lint alone. |
| `checks` | The sandbox checks, `agent-files`, `instruction-paths`, `claude-md-limit` and `treefmt`. |
| `formatter` | The program behind `nix fmt`. |
| `devShells.agent` | The commands `claude`, `codex`, `onboarding`, `escape-test`, `gate`, `gitlint-branch` and `treefmt`, with `git absorb` and `agent.packages`. |
| `devShells.default` | The same shell. A project can replace it. |
| `packages.agent-files` | The skills and rules that a session gets. |

A project with a dev shell of its own takes the commands from the
shared shell:

```nix
perSystem = { config, pkgs, ... }: {
  devShells.default = pkgs.mkShell {
    inputsFrom = [ config.devShells.agent ];
    packages = [ pkgs.cargo ];
  };
};
```

## Options

All options are in `perSystem`. `flake-module.nix` declares each one
with its description.

| Option | Meaning |
|---|---|
| `agent.name` | The name of the project, and the prefix of the host paths of the sandbox. Two projects with different names share no token and no state. Required. |
| `agent.facts.reviewBase` | The branch that a topic branch is reviewed against. Required. |
| `agent.facts.titlePrefixes` | The areas that a commit title can start with. Required. |
| `agent.facts.absorb` | The command for `git absorb`. The default is `git absorb`. |
| `agent.facts.architectureDocs` | The directory of design documents, or `null`. |
| `agent.skills.<name>` | The directory of one skill. |
| `agent.rules.<name>.source` | The file of one rule, with no header. |
| `agent.rules.<name>.paths` | The globs that the rule applies to. An empty list loads the rule in each session. |
| `agent.hooks.<name>` | One hook of Claude Code: `event`, `matcher` and `command`. |
| `agent.packages` | Packages for the dev shell and for the path of a session. |
| `agent.sandbox.user` | The unprivileged user that the sandbox runs as. The default is `agent`. `null` runs the sandbox as you. |
| `agent.sandbox.worktrees` | `true` lets a session edit and commit in each working tree of the repository. |
| `agent.sandbox.*` | The other parameters of the sandbox, such as `allowedHosts` and `credentials`. `docs/SANDBOX.md` lists them. |
| `agent.instructions.minFiles` | The fewest files that `instruction-paths` must find. |
| `agent.instructions.maxLines` | The most lines of `CLAUDE.md`. |
| `gate.steps.<name>` | A shell command that the gate runs after the checks. |
| `gate.nixArguments`, `gate.devShell` | See "A long run". |
| `treefmt.*` | The options of the `treefmt-nix` module. |

If a required option has no value, the evaluation of the flake stops.
The message names the option.

## What the agent sees

The module builds the skills, the rules and the facts into one store
path. The sandbox binds that path over the `skills` and `rules`
directories of the agent state, read-only. Claude Code reads both in
each session. The hooks reach the session in the settings that the
launcher passes.

- To read what a session gets, run `nix build .#agent-files`.
- The rule `Project facts` holds the values of `agent.facts`.
- A skill or a rule under `.claude/` of the checkout belongs to the
  project. The agent reads it as before.
- A session that does not start in the sandbox gets no shared skill
  and no shared rule.

## Sets

A set is a module with skills, rules or hooks for one subject. The
default module holds the set `core`. Import each other set by name:

```nix
imports = [
  inputs.sandbox.flakeModules.default
  inputs.sandbox.flakeModules.python
  inputs.sandbox.flakeModules.comments
];

perSystem.agent.rules = {
  # Replace the default paths of a rule.
  python.paths = [ "tools/**/*.py" ];
  # The rule for comments has no default paths.
  comments.paths = [ "src/**/*.rs" ];
};
```

| Set | Content | Default paths |
|---|---|---|
| `core` | The workflow skills, the rules `doctrine` and `prose`, the gate hook. | `prose`: documentation files. |
| `comments` | The rule for code comments. | None. The project must give them. |
| `python` | The rule for Python. | `**/*.py` |
| `shell` | The rule for shell scripts. | `**/*.sh`, `**/*.bash` |

## Additions of the project

A project adds to each option in the same way as a set. Put the
additions in a module of the project:

```nix
# nix/agent.nix
{
  perSystem =
    { pkgs, ... }:
    {
      agent = {
        skills.review-pcb = ../agent/skills/review-pcb;
        rules.firmware = {
          source = ../agent/rules/firmware.md;
          paths = [ "firmware/**/*.rs" ];
        };
        packages = [ pkgs.kicad-small ];
        sandbox.allowedHosts = [ "docs.espressif.com" ];
      };

      checks.licences = pkgs.runCommand "licences" { } ''
        bash ${../tools/check_licences.sh} ${../.}
        touch $out
      '';
    };
}
```

A list such as `allowedHosts` joins the lists of each module. Two
modules that give the same skill or the same rule stop the
evaluation.

## The gate

`nix run .#gate` is the one command that must pass before a merge. A
run has these parts:

| Part | What it does |
|---|---|
| The checks | The gate evaluates the flake once. It builds every entry of `checks` that is not in the store, in one parallel build. A failed check does not stop the other checks. |
| `flake-eval` | Evaluates every other output of the flake. |
| `commit-messages` | Lints the commit messages of the branch. |
| One step for each `gate.steps` entry | Runs the command of the project. |

A run prints its progress, with the time of each line:

```
gate: commit 201e41a00d5f
[0:00] running flake-eval
[0:12] evaluated 13 checks
[0:13] 4 of 13 checks are already in the store
[0:13] building 9 checks
[0:21] passed  nixfmt
[0:29] FAILED  shellcheck
[0:49] ... building gate-test
[0:52] passed  gate
[0:52] passed  flake-eval
[0:52] running commit-messages
[0:53] passed  commit-messages

  passed   flake-eval
  FAILED   shellcheck
  passed   commit-messages
checks: 4 cached, 8 built, 0 building, 0 queued, 1 failed
gate: FAILED: 1 of 15 failed in 53 s; read one with `nix run .#gate -- log <name>`
```

- A check has a line when its build ends. The gate prints the text of
  each error that nix reports.
- The gate prints a line after 20 seconds of silence. The line names
  the builds that are open, or the step that runs.
- The table at the end shows each check that failed and every step.
  The line `checks:` counts every check.

The gate keeps the result and the logs. Do not pipe the output and do
not cut it down. Use these commands:

```
nix run .#gate                 # run the gate
nix run .#gate -- status       # print the table of the newest run
nix run .#gate -- log <name>   # print the log of one check or step
```

- The gate runs on the tree as it stands, so it serves before a
  commit as well. Its first line says when the tree had uncommitted
  changes and names the untracked files, which a flake cannot see.
  `status` marks a run as stale once the tree has changed.
- The newest run of a worktree is kept in its git directory. Nothing
  is written to the checkout.
- The gate runs the caller's `nix`, from the top of the checkout.

A project adds a check in the usual way, as an entry of its flake's
`checks`. The gate builds every entry, so nothing is listed twice. A
step that cannot run in a build, because it needs the git history or
the network, is an entry of `gate.steps`:

```nix
perSystem.gate.steps = {
  licences = "bash tools/check-licences.sh";
};
```

A step is a shell command. It runs after the checks and fails the
gate when it exits with an error. Its name can hold letters, digits,
`.`, `_` and `-`. It must differ from the name of every check and
from `flake-eval` and `commit-messages`. The gate refuses to start
with a name it cannot use.

### A long run

A build of many small derivations can take a long time. The gate
prints a line for each build that ends, with the count of the builds
that are done:

```
[4:12] finished serde-1.0.219 in 9 s, 41 of 230 builds
[4:35] ... building tokio-1.44.1, hyper-1.6.0 and 6 more
```

- To watch a run, start it in a second terminal, or let the agent
  start it in the background and open that shell.
- To read a run from another terminal, use
  `nix run .#gate -- status`.

Two more options of `gate` change how a run starts:

```nix
perSystem.gate = {
  # Enter this dev shell of the flake first. The run then uses the
  # tools of the project.
  devShell = "default";
  # Pass these arguments to each nix command of the run.
  nixArguments = [ "--max-jobs" "8" ];
};
```

### The hook

The hook `gate-invocation` of the set `core` holds an agent to the
three forms of the gate command. It refuses a gate that is piped,
chained, redirected or started with another argument. The hook is a
store path in the settings of the session, so a project has no file
and no settings entry for it.

## Update to a newer framework

Run `nix flake update sandbox` and commit the lock file. The next
session gets the new skills and rules. The next gate run uses the new
checks.

## Change a shared file while working in a project

Make the change in a checkout of the framework repository. To try the
change with no commit in the project, give the checkout to one
command:

```
nix develop --override-input sandbox path:<path of the checkout>
```

A session that starts from that shell gets the changed skills and
rules. The skill `update-doctrine` holds the steps for an agent.
