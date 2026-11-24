# The tests of the doctrine, as flake checks. Each one runs a part of
# `lib/` or `sets/` on fixtures or on a scratch project.
{ pkgs }:
let
  # test <name> <inputs> <environment> <script>: a check that passes
  # when the script does.
  test =
    name: inputs: environment: script:
    pkgs.runCommand "${name}-test" ({ nativeBuildInputs = inputs; } // environment) ''
      ${script}
      touch $out
    '';

  gitlint = import ../lib/gitlint.nix {
    inherit pkgs;
    reviewBase = "main";
  };
in
{
  gitlint-rules = test "gitlint-rules" [ pkgs.git pkgs.gitlint ] { } ''
    bash ${./.}/gitlint/run.sh ${../sets/core/gitlint} ${./.}/gitlint
  '';

  # The gitlint app on a scratch repository, with each source of the
  # review base.
  gitlint-app = test "gitlint-app" [ pkgs.git ] { } ''
    bash ${./.}/gitlint/app.sh ${pkgs.lib.getExe gitlint}
  '';

  instruction-checks = test "instruction-checks" [ pkgs.python3 ] { } ''
    bash ${./.}/checks/run.sh ${../lib} ${./checks}
  '';

  # The gate on a scratch repository with a stand-in for nix.
  gate =
    let
      withStep = import ../lib/gate.nix {
        inherit pkgs gitlint;
        steps.extra = "true";
      };
    in
    test "gate" [ pkgs.git pkgs.python3 ] { GATE_LIB = ../lib; } ''
      python3 -m unittest discover --start-directory ${./gate}
      test -x ${pkgs.lib.getExe withStep}
    '';

  # The gate hook on the commands it must pass and refuse.
  hook = test "hook" [ pkgs.python3 ] { GATE_HOOK = ../sets/core/hooks/gate_invocation.py; } ''
    python3 -m unittest discover --start-directory ${./hook}
  '';

  # The agent files: a skill, a rule with paths, a rule without, and
  # the facts.
  files =
    let
      skill = pkgs.writeTextDir "SKILL.md" "A skill.\n";
      rule = pkgs.writeText "rule.md" "# A rule\n";
      mk =
        args:
        import ../lib/files.nix (
          {
            inherit pkgs;
            skills.sample = skill;
            rules = {
              scoped = {
                source = rule;
                paths = [ "src/**/*.x" ];
              };
              everywhere = {
                source = rule;
                paths = [ ];
              };
            };
            facts = {
              reviewBase = "origin/main";
              absorb = "git absorb";
              titlePrefixes = [
                "one"
                "two"
              ];
              architectureDocs = null;
            };
          }
          // args
        );
      files = mk { };
      rejected = result: !(builtins.tryEval result.outPath).success;
    in
    assert rejected (mk {
      rules.project = {
        source = rule;
        paths = [ ];
      };
    });
    test "files" [ ] { } ''
      test -f ${files}/skills/sample/SKILL.md
      test "$(head -n 3 ${files}/rules/scoped.md | tr '\n' '|')" = '---|paths:|  - "src/**/*.x"|'
      test "$(head -n 1 ${files}/rules/everywhere.md)" = "# A rule"
      grep -qF -- '- Review base: `origin/main`' ${files}/rules/project.md
      grep -qF -- '- Title prefixes: `one`, `two`' ${files}/rules/project.md
      grep -qF -- '- Architecture docs: none' ${files}/rules/project.md
    '';
}
