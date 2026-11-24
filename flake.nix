# The agent sandbox flake: a bubblewrap sandbox that runs a coding agent
# with its permission prompts off, exported as a library a project
# imports and calls once.
#
#   sandbox.lib.mkSandbox { inherit pkgs; name = "my-agent"; ... }
#   # => { apps = { claude, codex, escape-test }; checks = { ... }; }
#
# The parameters are in lib/default.nix and the threat model is in
# docs/SANDBOX.md. The apps and checks this flake has itself are the
# sandbox with every parameter at its default.
{
  description = "Bubblewrap sandbox for coding agents, as an importable flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # The agents, each on the nixpkgs pin its own flake tests against,
    # so a nixpkgs bump here cannot break an agent release.
    claude-code-nix.url = "github:sadjow/claude-code-nix";
    codex-cli-nix.url = "github:sadjow/codex-cli-nix";
  };

  outputs =
    {
      self,
      nixpkgs,
      claude-code-nix,
      codex-cli-nix,
    }:
    let
      # bubblewrap is Linux only, so no darwin system is listed.
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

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

      default = forAllSystems (pkgs: mkSandbox { inherit pkgs; });

      # The example flake, evaluated against this tree in place of its
      # pinned input, so `nix flake check` here builds what a consumer
      # of the example would.
      example = (import ./examples/minimal/flake.nix).outputs {
        self = example;
        inherit nixpkgs;
        sandbox = self;
      };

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
          defaultUser = "agent";
          claude = {
            skills = pkgs.emptyDirectory;
            rules = pkgs.emptyDirectory;
            settings.hooks = { };
          };
        };
    in
    {
      lib = { inherit mkSandbox; };

      apps = forAllSystems (pkgs: default.${pkgs.stdenv.hostPlatform.system}.apps);

      checks = forAllSystems (
        pkgs:
        let
          inherit (pkgs.lib) fileset;

          # Each gate reads only the files it lints, so its hash does
          # not churn when an unrelated file changes.
          sourceOf =
            ext:
            fileset.toSource {
              root = ./.;
              fileset = fileset.fileFilter (file: file.hasExt ext) ./.;
            };
        in
        default.${pkgs.stdenv.hostPlatform.system}.checks
        // pkgs.lib.mapAttrs' (n: v: pkgs.lib.nameValuePair "full-${n}" v) (everyParameter pkgs).checks
        // pkgs.lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") (
          pkgs.lib.mapAttrs' (n: v: pkgs.lib.nameValuePair "example-${n}" v) example.checks.x86_64-linux
        )
        // {
          # nixfmt over every .nix file, matching `nix fmt`.
          nixfmt =
            pkgs.runCommand "nixfmt-check"
              {
                nativeBuildInputs = [ pkgs.nixfmt ];
              }
              ''
                find ${sourceOf "nix"} -name '*.nix' -print0 | xargs -0 nixfmt --check
                touch $out
              '';

          # pyflakes over the two python programs. The shell scripts are
          # fragments a nix expression assembles, so their shellcheck
          # gate is the agent-programs check, which builds each whole
          # program.
          pyflakes =
            pkgs.runCommand "pyflakes-check"
              {
                nativeBuildInputs = [ pkgs.python3Packages.pyflakes ];
              }
              ''
                find ${sourceOf "py"} -name '*.py' -print0 | xargs -0 pyflakes
                touch $out
              '';
        }
      );

      # `nix fmt` entry point, matching the nixfmt check.
      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.gitlint
            pkgs.nixfmt
            pkgs.shellcheck
          ];
        };
      });
    };
}
