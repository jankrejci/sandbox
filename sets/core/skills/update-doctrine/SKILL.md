---
name: update-doctrine
description: Change a shared skill, rule or gitlint rule while working in a project that syncs it. Makes the change in the doctrine repository's local checkout and brings it into this project to try, without editing the synced copy. Use when a synced file under .claude/ needs to change, or when the user asks to improve a shared skill or rule during other work.
---

# Update the doctrine

The skills and rules under `.claude/` that are listed in
`.claude/doctrine.lock` are copies. Their source is the doctrine
repository, which this project's flake takes as an input. A change
made to a copy is lost on the next sync, and the sync stops on it.
So the change is made at the source, and synced back.

A file under `.claude/` that is not in the manifest belongs to this
project. Edit it here; this skill does not apply.

## Find the source

1. The input is the one whose `lib.mkDoctrine` the project's
   `flake.nix` calls. By convention it is named `doctrine`.
2. You need a local checkout of that repository. Look among the
   directories you were given access to. If there is none, ask the
   user where it is, or whether to clone it. Do not edit files in the
   nix store.

## Make the change there

Work in the doctrine checkout as in any other repository. Its own
`CLAUDE.md` and project facts apply while you are in it.

1. Make a topic branch from its review base. If the checkout uses
   worktrees, add one for the branch; do not switch a worktree that
   holds other work.
2. Edit the source of the file, not that repository's own synced
   copy. Its `CLAUDE.md` says where each kind of file lives.
3. Keep the text generic. The change will reach every project, so it
   must not name this project or state one of its facts. If what you
   need is specific to this project, stop: it belongs in this
   project's own rules, its `CLAUDE.md` or its project facts.
4. Run that repository's sync and its gate, `nix run .#gate`.
5. Commit there with `/commit`.

## Bring it into this project

The override reads committed work only, so commit first.

```
nix run .#sync-doctrine --override-input <input> git+file://<absolute path of the checkout>
```

The changed files are now in this project and take effect at once.
Go on with the work that needed them. Repeat both parts as often as
the change needs.

While the project runs on an unmerged doctrine branch:

- Do not commit the synced changes in this project yet. Its lock file
  would not match them, and `doctrine-drift` would fail for everyone
  else. Stage by name, as `/commit` says, and leave them out.
- The `doctrine-drift` step of this project's gate fails until the
  doctrine branch is merged, because the lock still names the older
  version. Every other step must pass. Say so in your report.

## Finish

Merging the doctrine branch is the user's decision. Tell them the
branch name and what changed. Once it is merged and pushed:

```
nix flake update <input>
nix run .#sync-doctrine
```

Then commit the lock file and the synced files in this project as one
commit of their own.

If the user decides against the change, run the plain sync. It
restores the pinned files.
