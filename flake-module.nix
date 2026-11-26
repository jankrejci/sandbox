# The flake-parts module a project imports to get the sandbox, the
# shared skills and rules, the commit lint, the gate and the formatter.
#
#   imports = [ inputs.sandbox.flakeModules.default ];
#   perSystem.agent.facts = {
#     reviewBase = "origin/main";
#     titlePrefixes = [ "docs" "flake" ];
#   };
#
# A shared set, such as `flakeModules.python`, and the additions of a
# project are modules that set the same options.
#
# The first argument holds what comes from the inputs of this flake, so
# a project needs none of them.
{
  # lib.mkSandbox of this flake.
  mkSandbox,
  treefmt-nix,
}:
{
  lib,
  flake-parts-lib,
  self,
  ...
}:
let
  inherit (lib) mkOption types;
in
{
  imports = [
    treefmt-nix.flakeModule
    ./doctrine/sets/core/module.nix
  ];

  options.perSystem = flake-parts-lib.mkPerSystemOption (
    { config, pkgs, ... }:
    let
      cfg = config.agent;

      files = import ./doctrine/lib/files.nix {
        inherit pkgs;
        inherit (cfg) skills rules facts;
      };

      # The entries of the hooks in the shape of the Claude Code
      # settings: the events, each with its matchers.
      hookSettings = lib.mapAttrs (
        _:
        map (hook: {
          inherit (hook) matcher;
          hooks = [
            {
              type = "command";
              inherit (hook) command;
            }
          ];
        })
      ) (lib.groupBy (hook: hook.event) (lib.attrValues cfg.hooks));

      # A parameter the project left unset keeps the default of
      # mkSandbox.
      sandbox = mkSandbox (
        lib.filterAttrs (_: value: value != null) cfg.sandbox
        // {
          inherit pkgs;
          inherit (cfg) name;
          extraPackages = cfg.packages;
          # Null is a value here and not a parameter left unset.
          inherit (cfg.sandbox) user;
          claude = {
            skills = "${files}/skills";
            rules = "${files}/rules";
            settings = lib.optionalAttrs (cfg.hooks != { }) { hooks = hookSettings; };
          };
        }
      );

      gitlint = import ./doctrine/lib/gitlint.nix {
        inherit pkgs;
        inherit (cfg.facts) reviewBase;
      };

      gate = import ./doctrine/lib/gate.nix {
        inherit pkgs gitlint;
        inherit (config.gate) steps devShell nixArguments;
      };

      # command <name> <app>: an app of the sandbox under the name a
      # person types in the dev shell.
      command =
        name: app:
        pkgs.writeShellScriptBin name ''
          exec ${app.program} "$@"
        '';

      # check <name> <command>: a check that passes when the command
      # does.
      check =
        name: text:
        pkgs.runCommand "${name}-check" { } ''
          ${text}
          touch $out
        '';

      listOfAttrs = types.listOf (types.attrsOf types.anything);
      nullOr =
        type: description:
        mkOption {
          type = types.nullOr type;
          default = null;
          description = "${description} Null keeps the default of `mkSandbox`.";
        };
      list =
        type: description:
        mkOption {
          type = types.listOf type;
          default = [ ];
          inherit description;
        };
    in
    {
      options.agent = {
        name = mkOption {
          type = types.str;
          example = "my-project";
          description = "The name of the project. It is the prefix of the host paths of the sandbox, such as `~/.config/<name>`, so two projects with different names share no token and no state.";
        };

        facts = {
          reviewBase = mkOption {
            type = types.str;
            example = "origin/main";
            description = "The branch a topic branch is reviewed and rebased against, as `<remote>/<branch>`.";
          };
          titlePrefixes = mkOption {
            type = types.listOf types.str;
            example = [
              "docs"
              "flake"
            ];
            description = "The areas a commit title can start with.";
          };
          absorb = mkOption {
            type = types.str;
            default = "git absorb";
            description = "How to run `git absorb` in the project, with the shell wrapper if it needs one.";
          };
          architectureDocs = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "The directory of design documents a review checks a branch against.";
          };
        };

        skills = mkOption {
          type = types.attrsOf types.path;
          default = { };
          description = "The skills of every session: a name to the directory that holds its `SKILL.md`.";
        };

        rules = mkOption {
          type = types.attrsOf (
            types.submodule {
              options = {
                source = mkOption {
                  type = types.path;
                  description = "The markdown file of the rule, with no header.";
                };
                paths = mkOption {
                  type = types.listOf types.str;
                  description = "The globs the rule applies to. An empty list loads the rule in every session.";
                };
              };
            }
          );
          default = { };
          description = "The rules of every session.";
        };

        hooks = mkOption {
          type = types.attrsOf (
            types.submodule {
              options = {
                event = mkOption {
                  type = types.str;
                  example = "PreToolUse";
                  description = "The Claude Code event the hook runs on.";
                };
                matcher = mkOption {
                  type = types.str;
                  default = "";
                  description = "The tools the hook runs for. The empty string is every tool.";
                };
                command = mkOption {
                  type = types.str;
                  description = "The command of the hook. Name each program by its store path.";
                };
              };
            }
          );
          default = { };
          description = "The hooks of every Claude Code session.";
        };

        packages = list types.package "Packages for the dev shell and for the path of a session.";

        instructions = {
          minFiles = mkOption {
            type = types.ints.positive;
            default = 1;
            description = "The fewest instruction files the `instruction-paths` check must find.";
          };
          maxLines = mkOption {
            type = types.ints.positive;
            default = 200;
            description = "The most lines `CLAUDE.md` can have.";
          };
        };

        # The parameters of mkSandbox, which lib/default.nix describes
        # and validates. A list joins the lists of every module.
        sandbox = {
          allowedHosts = list types.str "Hostnames a session can reach.";
          allowedPatterns = list types.str "Extended regular expressions for hosts with no name.";
          connectPorts = list types.port "CONNECT ports beyond 443.";
          bridges = list (types.attrsOf types.anything) "Listeners inside the namespace: `{ name, host, port, loopback }`.";
          sshHosts = mkOption {
            type = listOfAttrs;
            default = [ ];
            description = "Hosts a session can ssh to: `{ name, host, user, port }`.";
          };
          credentials = mkOption {
            type = listOfAttrs;
            default = [ ];
            description = "The tokens the operator keeps for a session.";
          };
          gitHost = nullOr types.str "The git host whose ssh URLs are rewritten to https.";
          promptExtra = nullOr types.path "A file appended to the base prompt of each agent.";
          sharedCaches = nullOr (types.listOf types.str) "Home-relative paths every checkout shares.";
          limits = nullOr (types.attrsOf types.ints.positive) "`tmpfsSizeMiB` and `shmSizeMiB`.";
          worktrees = nullOr types.bool "True binds every working tree of the repository into a session, so that it edits and commits in each.";
          user = mkOption {
            type = types.nullOr types.str;
            default = "agent";
            description = "The unprivileged user the sandbox runs as. Null runs it as the caller.";
          };
        };

        files = mkOption {
          type = types.package;
          readOnly = true;
          description = "The skills and the rules as one store path, which the sandbox binds into a session.";
        };
      };

      options.gate = {
        steps = mkOption {
          type = types.attrsOf types.str;
          default = { };
          description = "Shell commands the gate runs after the checks, a name to a command. A step is for what a flake check cannot do.";
        };
        nixArguments = list types.str "Arguments for each nix command of a gate run.";
        devShell = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "The dev shell a gate run enters first.";
        };
      };

      config = {
        agent.files = files;

        apps = sandbox.apps // {
          gate = {
            type = "app";
            program = lib.getExe gate;
            meta.description = "Run every check on the commit at HEAD and keep the result";
          };
          gitlint = {
            type = "app";
            program = lib.getExe gitlint;
            meta.description = "Lint the commit messages in <base>..HEAD";
          };
        };

        packages.agent-files = files;

        checks = sandbox.checks // {
          agent-files = files;
          instruction-paths = check "instruction-paths" "${lib.getExe pkgs.python3} ${./doctrine/lib/instruction_paths.py} ${self} ${toString cfg.instructions.minFiles}";
          claude-md-limit = check "claude-md-limit" "bash ${./doctrine/lib/claude_md_limit.sh} ${self} ${toString cfg.instructions.maxLines}";
        };

        devShells.agent = pkgs.mkShell {
          packages = [
            (command "claude" sandbox.apps.claude)
            (command "codex" sandbox.apps.codex)
            (command "escape-test" sandbox.apps.escape-test)
            (command "onboarding" sandbox.apps.onboarding)
            gate
            gitlint
            config.treefmt.build.wrapper
            pkgs.git-absorb
          ]
          ++ cfg.packages;
        };
        devShells.default = lib.mkDefault config.devShells.agent;
      };
    }
  );
}
