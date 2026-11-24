# The core set: the workflow skills, the two rules every project gets
# and the hook that holds a gate command to its approved forms. The
# default module of the flake imports it.
{ lib, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      agent = {
        skills = lib.genAttrs [
          "branch-cleanup"
          "commit"
          "fix-review"
          "review-branch"
          "simple-english"
          "skill-from-sessions"
          "update-doctrine"
        ] (name: ./skills + "/${name}");

        rules = {
          doctrine = {
            source = ./rules/doctrine.md;
            paths = [ ];
          };
          prose = {
            source = ./rules/prose.md;
            paths = lib.mkDefault [
              "docs/**/*.md"
              "**/README.md"
              "**/CONTRIBUTING.md"
            ];
          };
        };

        # The agent starts a hook with no dev shell around it, so the
        # command names its interpreter by the store path.
        hooks.gate-invocation = {
          event = "PreToolUse";
          matcher = "Bash";
          command = "${lib.getExe pkgs.python3} ${./hooks/gate_invocation.py}";
        };
      };
    };
}
