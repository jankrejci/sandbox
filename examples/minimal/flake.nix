# The smallest project: it imports the module, names itself and gives
# the two facts with no default.
#
#   nix develop             # claude, codex, gate, gitlint-branch, treefmt
#   nix run .#claude        # Claude Code in the sandbox, with the skills
#   nix run .#gate          # every check and the commit lint
#   nix run .#escape-test   # the escape battery, inside the same sandbox
{
  description = "A project that runs its coding agents in the sandbox";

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
        # A shared set is one more line:
        #
        #   inputs.sandbox.flakeModules.python
        #
        # The additions of the project are a module of the same shape,
        # which sets `perSystem.agent.skills.<name>`, `checks.<name>`
        # and the like.
      ];

      systems = [ "x86_64-linux" ];

      perSystem = {
        agent = {
          # The host paths are ~/.config/example-agent and its
          # siblings, so two projects with different names share
          # nothing.
          name = "example-agent";
          facts = {
            reviewBase = "origin/main";
            titlePrefixes = [
              "docs"
              "flake"
            ];
          };
        };

        treefmt.programs.nixfmt.enable = true;
      };
    };
}
