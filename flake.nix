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
    in
    {
      # `nix fmt` entry point, matching the nixfmt check.
      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);

      # What a project calls from its own flake; see lib/default.nix.
      lib.mkDoctrine = import ./lib { setsDir = ./sets; };

      checks = forAllSystems (pkgs: {
        nixfmt = pkgs.runCommand "nixfmt-check" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
          find ${self} -name '*.nix' -print0 | xargs -0 nixfmt --check
          touch $out
        '';

        shellcheck = pkgs.runCommand "shellcheck-check" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
          cd ${self}
          find . -name '*.sh' -print0 | xargs -0 shellcheck --external-sources
          touch $out
        '';

        # Building the app runs the shellcheck of `writeShellApplication`,
        # which also knows the options the wrapper sets.
        gitlint-app = import ./lib/gitlint.nix { inherit pkgs; };

        # The sync and the drift check, run on a scratch project with
        # fixture sets.
        doctrine-sync =
          let
            mk =
              args:
              self.lib.mkDoctrine (
                {
                  inherit pkgs;
                  root = ./.;
                  setsDir = ./tests/doctrine/sets;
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
          pkgs.runCommand "doctrine-sync-test" { } ''
            test ! -e ${owned.files}/.claude/rules/general.md
            test -e ${owned.files}/.gitlint
            bash ${./tests}/doctrine/run.sh \
              ${a.apps.sync-doctrine.program} ${b.apps.sync-doctrine.program} \
              ${./lib/drift.sh} ${a.files} ${b.files} \
              ${owned.apps.sync-doctrine.program} ${owned.files}
            touch $out
          '';

        # The gate on a scratch repository with a stand-in for nix, and
        # the hook on the commands it must pass and refuse.
        gate =
          let
            withStep =
              name:
              self.lib.mkDoctrine {
                inherit pkgs;
                root = ./.;
                gate.steps.${name} = "true";
              };
            rejected = name: !(builtins.tryEval (withStep name).apps.gate.program).success;
          in
          assert rejected "a/b";
          assert rejected "flake-eval";
          pkgs.runCommand "gate-test"
            {
              nativeBuildInputs = [
                pkgs.git
                pkgs.python3
              ];
              GATE = ./lib/gate.py;
              GATE_HOOK = ./sets/core/hooks/gate_invocation.py;
            }
            ''
              python3 -m unittest discover --start-directory ${./tests/gate}
              test -x ${(withStep "extra").apps.gate.program}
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
              bash ${./tests/gitlint/run.sh} ${./sets/core/gitlint} ${./tests/gitlint}
              touch $out
            '';
      });
    };
}
