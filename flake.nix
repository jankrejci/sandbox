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
