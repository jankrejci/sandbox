# sandbox

A framework for projects that a coding agent works on, as one flake
module. It has two parts:

- A bubblewrap sandbox that runs the agent with its permission prompts
  off. The session sees its checkout, a private home and a read-only
  `/nix`. It reaches the network only through one allowlist proxy
  that logs each request.
- The skills, the rules, the commit lint, the gate and the formatter
  setup that each session and each project gets.

| Document | Content |
|---|---|
| [`docs/usage.md`](docs/usage.md) | How a project uses the module. |
| [`docs/SANDBOX.md`](docs/SANDBOX.md) | The threat model and the runbook of the sandbox. |
| [`docs/authoring.md`](docs/authoring.md) | How to change this repository. |

## Use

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
        inputs.sandbox.flakeModules.python # a shared set
        ./nix/agent.nix # the additions of the project
      ];
      systems = [ "x86_64-linux" ];

      perSystem = {
        agent = {
          name = "my-agent";
          facts = {
            reviewBase = "origin/main";
            titlePrefixes = [ "docs" "flake" ];
          };
          sandbox = {
            allowedHosts = [ "api.github.com" ];
            gitHost = "github.com";
            credentials = [
              {
                name = "github";
                host = "github.com";
                git = true; # git answers with the token
                env = "GH_TOKEN"; # and the gh client reads it
                write = true; # a second token, bound by --write
              }
            ];
          };
        };
        treefmt.programs.nixfmt.enable = true;
      };
    };
}
```

```
nix develop        # a shell with the commands below
claude             # Claude Code in the sandbox, with the shared skills
claude --write     # bind the write tokens for this session
claude --board     # reach a board plugged into this machine
codex              # Codex in the sandbox
gate               # each check and the commit lint in one run
onboarding         # make this host and this checkout ready; `claude` runs it first
escape-test        # the escape battery; it never changes the host
nix fmt            # the formatters of the project
```

Each command is also a flake app, such as `nix run .#claude`.

A shared set and the additions of a project are modules that set the
same options, so a project adds a skill, a rule, a hook, a check or a
host in the shape that the framework uses.
[`examples/minimal`](examples/minimal/flake.nix) is the smallest
project.

A project without `flake-parts` can call `lib.mkSandbox` and gets the
sandbox alone. `docs/SANDBOX.md` lists its parameters.

## Status

The sandbox is written and passes its own gates. On one machine the
escape battery reported no escape on a plain clone, a clone with a
submodule and a bare repository with worktrees, as the operator and
as a dedicated user. That run was before the sandbox learned to bind
the skills and the rules.

This repository uses its own module. No other project uses it yet,
and no agent session ran in the sandbox. The remaining work is in
[`docs/plan/framework.md`](docs/plan/framework.md).

## Licence

Not decided, and nothing here is published until it is. The answer and
the licence file belong in this section.

## Development

```
nix develop        # the dev shell of a project, for this repository
nix fmt            # run the formatters and linters
nix run .#gate     # each check and the commit lint
```

The shell scripts in `scripts/` are fragments that `lib/` joins into
programs. The build of each program runs shellcheck on its text.

Linux only: bubblewrap has no macOS port.
