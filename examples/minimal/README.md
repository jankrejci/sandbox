# Minimal example

The smallest project that consumes the shared doctrine. Copy
`flake.nix` into a new project, or merge its `doctrine` parts into an
existing flake, then:

```
nix run .#sync-doctrine    # write the skills, rules, hook and gitlint files
$EDITOR .claude/project.md # fill in the project's facts
git add -A && git commit   # the synced files are committed
nix run .#gate             # builds every check and lints the messages
```

The synced files are not committed in this directory, so that the
repository does not carry one more copy of each skill. The root
flake's `example` check runs the sync on a copy of this directory
instead.
