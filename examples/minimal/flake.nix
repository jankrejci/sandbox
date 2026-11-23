# The smallest consumer: a project that runs its agents in the sandbox
# with every parameter at its default but the name.
#
#   nix run .#claude        # Claude Code, permission prompts off
#   nix run .#codex         # Codex, approvals off
#   nix run .#escape-test   # the escape battery, inside the same sandbox
#   nix flake check         # the sandbox's own gates, against this pin
{
  description = "A project that runs its coding agents in the sandbox";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    sandbox.url = "github:jankrejci/sandbox";
  };

  outputs =
    {
      self,
      nixpkgs,
      sandbox,
    }:
    let
      system = "x86_64-linux";
      agent = sandbox.lib.mkSandbox {
        pkgs = nixpkgs.legacyPackages.${system};
        # The host paths are ~/.config/example-agent and its siblings,
        # so two projects with different names share nothing.
        name = "example-agent";
      };
    in
    {
      apps.${system} = agent.apps;
      checks.${system} = agent.checks;
    };
}
