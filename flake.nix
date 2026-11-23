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

          # The gitlint app on a scratch repository, with each source of
          # the review base.
          gitlint-app =
            pkgs.runCommand "gitlint-app-test"
              {
                nativeBuildInputs = [
                  pkgs.git
                  pkgs.gitlint
                ];
              }
              ''
                bash ${./tests}/gitlint/app.sh ${./lib/gitlint.sh} ${./sets/core/gitlint}
                touch $out
              '';

          # The real sets render into one tree without a clash.
          doctrine-files = (doctrineFor pkgs).files;

          # The sync and the drift check, run on a scratch project with
          # fixture sets.
          doctrine-sync =
            let
              mkDoctrine = import ./lib { setsDir = ./tests/doctrine/sets; };
              mk =
                args:
                mkDoctrine (
                  {
                    inherit pkgs;
                    root = ./.;
                  }
                  // args
                );
              a = mk {
                sets = {
                  scoped = { };
                  required.paths = [ "fw/**/*.x" ];
                };
              };
              b = mk { };
              owned = mk { exclude = [ ".claude/rules/general.md" ]; };
              rejected = doctrine: !(builtins.tryEval doctrine.files.outPath).success;
            in
            assert rejected (mk {
              sets.unknown = { };
            });
            assert rejected (mk {
              sets.required = { };
            });
            assert rejected (mk {
              sets.scoped.path = [ ];
            });
            assert rejected (mk {
              gate.devshell = "default";
            });
            pkgs.runCommand "doctrine-sync-test" { nativeBuildInputs = [ pkgs.python3 ]; } ''
              test ! -e ${owned.files}/.claude/rules/general.md
              test -e ${owned.files}/.gitlint
              bash ${./tests}/doctrine/run.sh \
                ${./lib/sync.py} ${./templates/project.md} \
                ${a.apps.sync-doctrine.program} ${b.apps.sync-doctrine.program} \
                ${owned.apps.sync-doctrine.program} \
                ${a.files} ${b.files} ${owned.files}
              touch $out
            '';

          # The gate on a scratch repository with a stand-in for nix.
          gate =
            let
              withStep = self.lib.mkDoctrine {
                inherit pkgs;
                root = ./.;
                gate.steps.extra = "true";
              };
            in
            pkgs.runCommand "gate-test"
              {
                nativeBuildInputs = [
                  pkgs.git
                  pkgs.python3
                ];
                GATE_LIB = ./lib;
              }
              ''
                python3 -m unittest discover --start-directory ${./tests/gate}
                test -x ${withStep.apps.gate.program}
                touch $out
              '';

          # The gate hook on the commands it must pass and refuse.
          hook =
            pkgs.runCommand "hook-test"
              {
                nativeBuildInputs = [ pkgs.python3 ];
                GATE_HOOK = ./sets/core/hooks/gate_invocation.py;
              }
              ''
                python3 -m unittest discover --start-directory ${./tests/hook}
                touch $out
              '';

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

          instruction-checks =
            pkgs.runCommand "instruction-checks-test" { nativeBuildInputs = [ pkgs.python3 ]; }
              ''
                bash ${./tests}/checks/run.sh ${./lib} ${./tests/checks}
                touch $out
              '';

          gitlint-rules =
            pkgs.runCommand "gitlint-rules-check"
              {
                nativeBuildInputs = [
                  pkgs.git
                  pkgs.gitlint
                ];
              }
              ''
                bash ${./tests}/gitlint/run.sh ${./sets/core/gitlint} ${./tests}/gitlint
                touch $out
              '';
        }
      );
    };
}
