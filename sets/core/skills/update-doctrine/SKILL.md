---
name: update-doctrine
description: Change a shared skill, rule or gitlint rule while working in a project that syncs it. Makes the change in a checkout or a clone of the doctrine repository and brings it into this project, without editing the synced copy. Use when a synced file under .claude/ needs to change, or when the user asks to improve a shared skill or rule during other work.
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
2. You need a checkout of that repository that you can write to.
   Look among the directories you were given access to. Do not edit
   files in the nix store.
3. If you can reach none, as in a session that sees only this
   project's checkout, clone the repository from the URL of the input.
   Put the clone outside this project's checkout, in your home
   directory. A clone like this ends with the session, so only a
   pushed branch survives it. If you cannot clone, ask the user.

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

There are two ways. Try the change first, and pin the branch when the
project must keep the change before the doctrine merges it.

### Try it

The override reads committed work only, so commit first.

```
nix run .#sync-doctrine --override-input <input> git+file://<absolute path of the checkout>
```

The changed files are now in this project and take effect at once.
The project's lock file does not change. Go on with the work that
needed the change. Repeat both parts as often as the change needs.

While the project runs on files that its lock does not name:

- Do not commit the synced changes in this project. Its lock file
  would not match them, and `doctrine-drift` would fail for everyone
  else. Stage by name, as `/commit` says, and leave them out.
- The `doctrine-drift` step of this project's gate fails, because the
  lock still names the older version. Every other step must pass. Say
  so in your report.

### Pin the branch

A pin makes the change part of this project: the lock names the
commit, so every machine and CI get the same files. It needs the
doctrine branch on the remote.

1. Push the doctrine branch. A push is the user's call, so ask first
   unless they asked for it. If you work in a clone that ends with
   the session, say that the change is lost without the push.
2. Pin the branch in this project:

   ```
   nix flake lock --override-input <input> <URL of the input, with the branch>
   nix run .#sync-doctrine
   ```

3. Run this project's gate. Every step passes now, `doctrine-drift`
   too.
4. Commit the lock file and the synced files as one commit of their
   own.

A rebase of the doctrine branch can remove the pinned commit. Pin
again after one.

## Finish

Merging the doctrine branch is the user's decision. Tell them the
branch name, what changed, and whether this project's lock names the
branch. Once it is merged and pushed:

```
nix flake update <input>
nix run .#sync-doctrine
```

Then commit the lock file and the synced files in this project as one
commit of their own.

If the user decides against the change, run `nix flake update <input>`
when the lock names the branch, then the plain sync. It restores the
pinned files.
