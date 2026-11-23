# The tests of this repository, as flake checks. Each one runs a part
# of `lib/` or `sets/` on fixtures or on a scratch project.
{
  pkgs,
  nixpkgs,
  # This flake, as a project that consumes it would see it.
  doctrine,
}:
let
  # test <name> <inputs> <environment> <script>: a check that passes
  # when the script does.
  test =
    name: inputs: environment: script:
    pkgs.runCommand "${name}-test" ({ nativeBuildInputs = inputs; } // environment) ''
      ${script}
      touch $out
    '';
in
{
  gitlint-rules = test "gitlint-rules" [ pkgs.git pkgs.gitlint ] { } ''
    bash ${./.}/gitlint/run.sh ${../sets/core/gitlint} ${./.}/gitlint
  '';

  # The gitlint app on a scratch repository, with each source of the
  # review base.
  gitlint-app = test "gitlint-app" [ pkgs.git pkgs.gitlint ] { } ''
    bash ${./.}/gitlint/app.sh ${../lib/gitlint.sh} ${../sets/core/gitlint}
  '';

  instruction-checks = test "instruction-checks" [ pkgs.python3 ] { } ''
    bash ${./.}/checks/run.sh ${../lib} ${./checks}
  '';

  # The gate on a scratch repository with a stand-in for nix.
  gate =
    let
      withStep = doctrine.lib.mkDoctrine {
        inherit pkgs;
        root = ../.;
        gate.steps.extra = "true";
      };
    in
    test "gate" [ pkgs.git pkgs.python3 ] { GATE_LIB = ../lib; } ''
      python3 -m unittest discover --start-directory ${./gate}
      test -x ${withStep.apps.gate.program}
    '';

  # The gate hook on the commands it must pass and refuse.
  hook = test "hook" [ pkgs.python3 ] { GATE_HOOK = ../sets/core/hooks/gate_invocation.py; } ''
    python3 -m unittest discover --start-directory ${./hook}
  '';

  # The sync and its two checks, run on scratch projects with fixture
  # sets.
  doctrine-sync =
    let
      mkDoctrine = import ../lib { setsDir = ./doctrine/sets; };
      mk =
        args:
        mkDoctrine (
          {
            inherit pkgs;
            root = ../.;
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
      rejected = result: !(builtins.tryEval result.files.outPath).success;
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
    test "doctrine-sync" [ pkgs.python3 ] { } ''
      test ! -e ${owned.files}/.claude/rules/general.md
      test -e ${owned.files}/.gitlint
      bash ${./.}/doctrine/run.sh \
        ${../lib/sync.py} ${../templates/project.md} \
        ${a.apps.sync-doctrine.program} ${b.apps.sync-doctrine.program} \
        ${owned.apps.sync-doctrine.program} \
        ${a.files} ${b.files} ${owned.files}
    '';

  # The example project, called the way an outside flake would be.
  example =
    let
      outputs = (import ../examples/minimal/flake.nix).outputs {
        self = { };
        inherit nixpkgs doctrine;
      };
      system = pkgs.stdenv.hostPlatform.system;
      apps = outputs.apps.${system};
      checks = outputs.checks.${system};
    in
    # The drift check cannot pass before a sync, so it is only
    # evaluated; the sync below shows the files it would compare.
    builtins.seq checks.doctrine-drift.drvPath (
      test "example" [ ] { } ''
        cp -r ${../examples/minimal} project
        chmod -R u+w project
        ${apps.sync-doctrine.program} "$PWD/project"
        test -f project/.claude/skills/commit/SKILL.md
        test -f project/.gitlint
        ${apps.sync-doctrine.program} "$PWD/project" | grep -q "0 written, 0 removed"
        grep -qF '/bin/python3.14 \"$CLAUDE_PROJECT_DIR/.claude/hooks/gate_invocation.py' project/.claude/settings.json
        test -x ${apps.gitlint.program}
        test -x ${apps.gate.program}
        test -e ${checks.instruction-paths} -a -e ${checks.claude-md-limit}
      ''
    );
}
