# sandbox

A bubblewrap sandbox that runs a coding agent with its permission
prompts off, as a flake a project imports. The namespace is the
protection: the session sees its checkout, a private home and a
read-only `/nix`, and reaches the network only through one allowlist
proxy that logs every request.

The threat model and the runbook are in
[`docs/SANDBOX.md`](docs/SANDBOX.md).

## Use

```nix
{
  inputs.sandbox.url = "github:jankrejci/sandbox";

  outputs = { nixpkgs, sandbox, ... }:
    let
      system = "x86_64-linux";
      agent = sandbox.lib.mkSandbox {
        pkgs = nixpkgs.legacyPackages.${system};
        name = "my-agent";
        allowedHosts = [ "api.github.com" ];
        gitHost = "github.com";
        credentials = [
          {
            name = "github";
            host = "github.com";
            git = true;       # git answers with the token
            env = "GH_TOKEN"; # and the gh client reads it
            write = true;     # a second token, bound by --write
          }
        ];
      };
    in
    {
      apps.${system} = agent.apps;
      checks.${system} = agent.checks;
    };
}
```

```
nix run .#claude            # Claude Code, permission prompts off
nix run .#codex             # Codex, approvals off
nix run .#escape-test       # the escape battery, inside the same sandbox
nix run .#claude -- --write # bind the write tokens for this session
nix run .#claude -- --board # reach a board plugged into this machine
```

Every parameter has a default, so `mkSandbox { inherit pkgs; }` is a
working sandbox that reaches the agent, the nix cache and crates.io.
The parameters and the credential shape are in the runbook, and
GitLab, Atlassian or any other service is one more entry in
`credentials`.  [`examples/minimal`](examples/minimal/flake.nix) is the smallest
consumer.

## Status

The sandbox is written and passes its own gates. On one machine the
escape battery reports no escape on a plain clone, a clone with a
submodule and a bare repository with worktrees, run as the operator and
as a dedicated user. No project consumes it yet, and no agent session
has run in it. The remaining work is in
[`docs/plan/extraction.md`](docs/plan/extraction.md).

## Licence

Not decided, and nothing here is published until it is. The answer and
the licence file belong in this section.

## Development

```
nix flake check    # the sandbox gates, nixfmt and pyflakes
nix fmt            # format the .nix files
nix develop        # shell with gitlint, nixfmt and shellcheck
```

The shell scripts in `scripts/` are fragments that `lib/` assembles
into programs, so their shellcheck gate is the build of each program,
which `nix flake check` runs.

Linux only: bubblewrap has no macOS port.
