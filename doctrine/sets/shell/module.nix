# The shell set: the rule for shell scripts.
{ lib, ... }:
{
  perSystem.agent.rules.shell = {
    source = ./rules/shell.md;
    paths = lib.mkDefault [
      "**/*.sh"
      "**/*.bash"
    ];
  };
}
