# Shared doctrine

Some skills and rules in this project are copies synced from a shared
doctrine repository. `.claude/doctrine.lock` lists every one of them.

- Read `.claude/project.md` before using a workflow skill. It holds
  this project's review base, title prefixes and the other facts the
  shared skills leave open.
- The workflow is `/commit` as each change is finished,
  `/review-branch` before a merge, `/fix-review` on its findings, and
  `/branch-cleanup` to tidy the history.
- Do not edit a file the manifest lists. To change one, use
  `/update-doctrine`, which makes the change at the source.
- `nix run .#gate` is the one way to check the project, before a
  commit and before a merge. It builds every check and lints the
  commit messages in one run, and prints its own progress. Do not
  run the checks one by one or by another command. Run the gate
  alone on its line: a hook refuses a gate that is piped, chained or
  redirected, and nothing needs cutting down. A run can be long, so
  start it in the background, where the user can watch it.
  `nix run .#gate -- status` prints the last result again and
  `nix run .#gate -- log <name>` prints the log of one check or step.
- `nix run .#sync-doctrine` writes the pinned copies again.
  `nix run .#gitlint` lints the commit messages alone.
- A skill, rule or instruction that is not in the manifest belongs to
  this project and is edited here.
