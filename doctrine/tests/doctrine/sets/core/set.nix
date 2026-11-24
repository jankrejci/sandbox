{
  # The settings entry that runs each hook of the set.
  hooks."gate_invocation.sh" = {
    event = "PreToolUse";
    matcher = "Bash";
  };
}
