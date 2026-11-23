{
  description = "The smallest project that consumes the shared doctrine";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    doctrine = {
      url = "github:jankrejci/skills";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      doctrine,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      doctrineFor =
        pkgs:
        doctrine.lib.mkDoctrine {
          inherit pkgs;
          root = ./.;
          # `core` is always synced. Name further sets here, each with
          # the paths its rules apply to in this project:
          #
          #   sets.<name>.paths = [ "src/**/*.rs" ];
          sets = { };
        };
    in
    {
      # sync-doctrine, gitlint and gate
      apps = forAllSystems (pkgs: (doctrineFor pkgs).apps);

      # doctrine-drift, doctrine-setup, instruction-paths and
      # claude-md-limit. A project with checks of its own merges the two
      # sets with `//`, and the gate then builds them too.
      checks = forAllSystems (pkgs: (doctrineFor pkgs).checks);
    };
}
