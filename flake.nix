{
  description = "Shared agent doctrine: workflow skills, rules, gitlint and checks a project syncs into its own checkout";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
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
    in
    {
      # `nix fmt` entry point, matching the nixfmt check.
      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);

      # What a project calls from its own flake; see lib/default.nix.
      lib.mkDoctrine = import ./lib { setsDir = ./sets; };

      apps = forAllSystems (pkgs: (doctrineFor pkgs).apps);

      packages = forAllSystems (pkgs: (doctrineFor pkgs).packages);

      checks = forAllSystems (
        pkgs:
        (doctrineFor pkgs).checks
        // {
          nixfmt = pkgs.runCommand "nixfmt-check" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
            find ${self} -name '*.nix' -print0 | xargs -0 nixfmt --check
            touch $out
          '';

          shellcheck = pkgs.runCommand "shellcheck-check" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
            cd ${self}
            find . -name '*.sh' -print0 | xargs -0 shellcheck --external-sources
            touch $out
          '';

          # The real sets render into one tree without a clash.
          doctrine-files = (doctrineFor pkgs).files;

          # Every Python file: the format, the lint rules of `ruff.toml`
          # and the strict type check.
          python =
            pkgs.runCommand "python-check"
              {
                nativeBuildInputs = [
                  pkgs.ruff
                  pkgs.mypy
                ];
              }
              ''
                cd ${self}
                export RUFF_CACHE_DIR=$TMPDIR/ruff
                ruff format --check .
                ruff check .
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
