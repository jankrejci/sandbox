# The comments set: the rule for code comments. It gives no paths,
# because only the project knows which of its files hold code, so a
# project that imports it must set `agent.rules.comments.paths`.
{
  perSystem.agent.rules.comments.source = ./rules/comments.md;
}
