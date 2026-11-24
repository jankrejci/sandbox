# The `gitlint` app: lint a branch with the flake-pinned gitlint, so a
# review and CI run the same linter.
{ pkgs }:
pkgs.writeShellApplication {
  name = "gitlint-branch";
  runtimeInputs = [
    pkgs.git
    pkgs.gitlint
  ];
  text = builtins.readFile ./gitlint.sh;
}
