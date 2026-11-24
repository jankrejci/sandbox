# The `gate` app: one command that runs every check of a project in one
# run that can be watched; see gate.py.
{
  pkgs,
  # The commit lint app, which the gate runs as a step.
  gitlint,
  # The project's own steps, a name to a shell command each. They run
  # after the checks, from the top of the checkout. A step is for what a
  # flake check cannot do, such as reading the git history. gate.py
  # says which names a step can have.
  steps ? { },
  # The dev shell of the flake that a run enters first, or null to run
  # with the tools of the caller.
  devShell ? null,
  # Arguments for every nix command of a run, such as an option the
  # evaluation of the flake needs or the number of build jobs.
  nixArguments ? [ ],
}:
let
  inherit (pkgs) lib;

  option = name: value: lib.escapeShellArg "--${name}=${value}";

  stepOptions = lib.mapAttrsToList (
    name: command: option "step" "${name}=${pkgs.writeShellScript "gate-step" command}"
  ) steps;
in
pkgs.writeShellApplication {
  name = "gate";
  # `nix` is the caller's own, so the gate builds with the same nix and
  # the same settings as every other command in the project.
  runtimeInputs = [ pkgs.git ];
  text = ''
    exec ${lib.getExe pkgs.python3} ${./gate.py} \
      --system ${pkgs.stdenv.hostPlatform.system} \
      --gitlint ${lib.getExe gitlint} \
      ${
        lib.concatStringsSep " " (
          lib.optional (devShell != null) (option "dev-shell" devShell)
          ++ map (option "nix-argument") nixArguments
          ++ stepOptions
        )
      } "$@"
  '';
}
