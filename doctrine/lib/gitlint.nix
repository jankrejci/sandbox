# The `gitlint` app: lint a branch with the gitlint and the rules of
# this flake, so a review and CI run the same linter.
{
  pkgs,
  # The gitlint configuration and the directory of the custom rules.
  config ? ../sets/core/gitlint/.gitlint,
  rules ? ../sets/core/gitlint/.gitlint-rules,
  # The review base of the project, used when the caller and the branch
  # name none.
  reviewBase,
}:
pkgs.writeShellApplication {
  name = "gitlint-branch";
  runtimeInputs = [
    pkgs.git
    pkgs.gitlint
  ];
  text = ''
    exec bash ${./gitlint.sh} ${config} ${rules} ${pkgs.lib.escapeShellArg reviewBase} "$@"
  '';
}
