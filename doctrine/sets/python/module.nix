# The python set: the rule for Python sources.
{ lib, ... }:
{
  perSystem.agent.rules.python = {
    source = ./rules/python.md;
    paths = lib.mkDefault [ "**/*.py" ];
  };
}
