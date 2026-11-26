# The framework flake: the sandbox that runs a coding agent with its
# permission prompts off, and the skills, rules and checks every session
# in it gets. A project imports one module:
#
#   imports = [ inputs.sandbox.flakeModules.default ];
#
# flake-module.nix holds the options. The sandbox alone is
# `lib.mkSandbox`, whose parameters are in lib/default.nix and whose
# threat model is docs/SANDBOX.md. This flake imports its own module,
# so its apps, checks and dev shell are those of a project.
{
  description = "A sandbox for coding agents with shared skills, rules and checks, as a flake module";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The agents, each on the nixpkgs pin its own flake tests against,
    # so a nixpkgs bump here cannot break an agent release.
    claude-code-nix.url = "github:sadjow/claude-code-nix";
    codex-cli-nix.url = "github:sadjow/codex-cli-nix";
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      flake-parts,
      treefmt-nix,
      claude-code-nix,
      codex-cli-nix,
    }:
    let
      # The agents come from this flake's own inputs, at the system of
      # the pkgs the consumer passes.
      mkSandbox =
        args:
        let
          inherit (args.pkgs.stdenv.hostPlatform) system;
        in
        import ./lib {
          claudeCode = claude-code-nix.packages.${system}.default;
          codexCli = codex-cli-nix.packages.${system}.default;
        } args;

      flakeModules = {
        default = import ./flake-module.nix { inherit mkSandbox treefmt-nix; };
        comments = ./doctrine/sets/comments/module.nix;
        python = ./doctrine/sets/python/module.nix;
        shell = ./doctrine/sets/shell/module.nix;
      };

      # The example flake, evaluated against this tree in place of its
      # pinned input, so the checks here build what a consumer of the
      # example would.
      exampleInputs = {
        inherit nixpkgs flake-parts;
        sandbox = self;
        self = example // {
          outPath = ./examples/minimal;
          inputs = exampleInputs;
        };
      };
      example = (import ./examples/minimal/flake.nix).outputs exampleInputs;

      # A sandbox with every parameter set, so each one is evaluated,
      # validated and built into a program on every check.
      everyParameter =
        pkgs:
        mkSandbox {
          inherit pkgs;
          name = "full-agent";
          allowedHosts = [
            "github.com"
            "api.github.com"
          ];
          allowedPatterns = [ "192\\.168\\.[0-9]+\\.[0-9]+" ];
          connectPorts = [ 8443 ];
          bridges = [
            {
              name = "probe";
              host = "probe.example.org";
              port = 1337;
              loopback = "127.1.0.1";
            }
          ];
          sshHosts = [
            {
              name = "lab";
              host = "lab.example.org";
            }
          ];
          credentials = [
            {
              name = "github";
              host = "github.com";
              git = true;
              env = "GH_TOKEN";
              write = true;
              prompt = "a GitHub fine-grained token";
              help = "github.com/settings/personal-access-tokens: Contents read-only";
            }
            {
              name = "tracker";
              host = "tracker.example.org";
              askUser = true;
              env = "TRACKER_TOKEN";
              userEnv = "TRACKER_USER";
            }
            # A token with no declared use is a file the session reads.
            { name = "plain"; }
          ];
          gitHost = "github.com";
          extraPackages = [ pkgs.hello ];
          promptExtra = pkgs.writeText "prompt-extra.txt" "This project has no extra rules.\n";
          sharedCaches = [ ".cache/example/" ];
          limits.tmpfsSizeMiB = 1024;
          user = "agent";
          worktrees = true;
          claude = {
            skills = pkgs.emptyDirectory;
            rules = pkgs.emptyDirectory;
            settings.hooks = { };
          };
        };
    in
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        flakeModules.default
        flakeModules.comments
        flakeModules.python
        flakeModules.shell
      ];

      # bubblewrap is Linux only, so no darwin system is listed.
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      flake = {
        lib = { inherit mkSandbox; };
        inherit flakeModules;
      };

      perSystem =
        { pkgs, system, ... }:
        let
          inherit (pkgs) lib;
          prefixed = prefix: lib.mapAttrs' (name: lib.nameValuePair "${prefix}-${name}");
        in
        {
          agent = {
            name = "agent-sandbox";
            sandbox = {
              user = "agent";
              worktrees = true;
            };
            facts = {
              reviewBase = "origin/main";
              titlePrefixes = [
                "ci"
                "docs"
                "doctrine"
                "examples"
                "flake"
                "gitlint"
                "lib"
                "prompts"
                "rules"
                "scripts"
                "skills"
                "tests"
              ];
            };
            rules.comments.paths = [
              "**/*.nix"
              "**/*.sh"
              "**/*.py"
            ];
          };

          # The two sandbox programs in Python predate the python rule
          # and keep their own layout, so ruff leaves them and pyflakes
          # reads them below.
          treefmt.programs = {
            nixfmt.enable = true;
            ruff-format = {
              enable = true;
              excludes = [ "scripts/*.py" ];
            };
            ruff-check = {
              enable = true;
              excludes = [ "scripts/*.py" ];
            };
            shellcheck = {
              enable = true;
              external-sources = true;
              # The sandbox scripts are fragments that lib/ joins into
              # programs, and the build of each program lints its text.
              excludes = [
                "scripts/*.sh"
                "tests/hardening.sh"
              ];
            };
          };

          checks =
            prefixed "full" (everyParameter pkgs).checks
            // lib.optionalAttrs (system == "x86_64-linux") (prefixed "example" example.checks.x86_64-linux)
            // {
              # The strict type check of every Python file. It reads
              # whole programs, so it is a check of its own and no
              # linter of one file.
              mypy = pkgs.runCommand "mypy-check" { nativeBuildInputs = [ pkgs.mypy ]; } ''
                cd ${./doctrine}
                mypy --config-file ${./mypy.ini} --cache-dir "$TMPDIR/mypy" \
                  lib tests sets/core/hooks sets/core/gitlint/.gitlint-rules/*.py
                touch $out
              '';

              pyflakes =
                pkgs.runCommand "pyflakes-check" { nativeBuildInputs = [ pkgs.python3Packages.pyflakes ]; }
                  ''
                    pyflakes ${./scripts}/*.py
                    touch $out
                  '';
            }
            // import ./doctrine/tests { inherit pkgs; };
        };
    };
}
