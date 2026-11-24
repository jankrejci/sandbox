{
  # The settings entry that runs each hook of the set.
  hooks."gate_invocation.py" = {
    event = "PreToolUse";
    matcher = "Bash";
  };
}
