{
  description = "Shared agent doctrine: workflow skills, rules, gitlint and checks a project syncs into its own checkout";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Only this repository's own formatters and linters come from here.
    # `lib.mkDoctrine` does not use it, so a project needs no such input.
    checks = {
      url = "github:jankrejci/checks/jkr/init";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      checks,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      # This repository consumes itself: its own `.claude/` is the synced
      # `core` set, and the checks a project gets run here too.
      doctrineFor =
        pkgs:
        self.lib.mkDoctrine {
          inherit pkgs;
          root = ./.;
          sets = {
            comments.paths = [
              "**/*.nix"
              "**/*.sh"
              "**/*.py"
            ];
            python = { };
            shell = { };
          };
        };

      # The formatters and linters of this repository.
      checksFor =
        pkgs:
        checks.lib.mkChecks {
          inherit pkgs;
          root = ./.;
          treefmt.programs = {
            nixfmt.enable = true;
            ruff-format.enable = true;
            ruff-check.enable = true;
            shellcheck = {
              enable = true;
              external-sources = true;
            };
          };
        };
    in
    {
      # `nix fmt` runs every formatter and linter on the tree.
      formatter = forAllSystems (pkgs: (checksFor pkgs).formatter);

      # What a project calls from its own flake; see lib/default.nix.
      lib.mkDoctrine = import ./lib { setsDir = ./sets; };

      apps = forAllSystems (pkgs: (doctrineFor pkgs).apps);

      packages = forAllSystems (pkgs: (doctrineFor pkgs).packages);

      checks = forAllSystems (
        pkgs:
        (doctrineFor pkgs).checks
        // (checksFor pkgs).checks
        // {
          # The real sets render into one tree without a clash.
          doctrine-files = (doctrineFor pkgs).files;

          # The strict type check of every Python file. It reads whole
          # programs, so it is a check of its own and no linter of one
          # file.
          mypy = pkgs.runCommand "mypy-check" { nativeBuildInputs = [ pkgs.mypy ]; } ''
            cd ${self}
            mypy --cache-dir "$TMPDIR/mypy" \
              lib tests sets/core/hooks sets/core/gitlint/.gitlint-rules/*.py
            touch $out
          '';
        }
        // import ./tests {
          inherit pkgs nixpkgs;
          doctrine = self;
        }
      );
    };
}
