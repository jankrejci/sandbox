---
name: update-doctrine
description: Change a shared skill, rule, hook or gitlint rule while working in a project that gets it from the framework flake. Makes the change in a checkout or a clone of the framework repository and tries it from this project. Use when a shared skill or rule needs to change, or when the user asks to improve one during other work.
---

# Update the doctrine

The shared skills and rules of this session come from a flake input
of the project, the framework. They are in the nix store and in your
read-only state directory, so they cannot be edited where you read
them. The change is made in the framework repository.

A skill or rule under `.claude/` of this checkout belongs to this
project. Edit it here; this skill does not apply.

## Find the source

1. The input is the one whose `flakeModules.default` the project's
   `flake.nix` imports.
2. You need a checkout of that repository that you can write to.
   Look among the directories you were given access to. Do not edit
   files in the nix store.
3. If you can reach none, clone the repository from the URL of the
   input. Put the clone outside this project's checkout, in your home
   directory. A clone like this ends with the session, so only a
   pushed branch survives it. If you cannot clone, ask the user.

## Make the change there

Work in the framework checkout as in any other repository. Its own
`CLAUDE.md` and project facts apply while you are in it.

1. Make a topic branch from its review base. If the checkout uses
   worktrees, add one for the branch; do not switch a worktree that
   holds other work.
2. Edit the file. Its `CLAUDE.md` says where each kind of file lives.
3. Keep the text generic. The change will reach every project, so it
   must not name this project or state one of its facts. If what you
   need is specific to this project, stop: it belongs in this
   project's own rules, its `CLAUDE.md` or its facts in the flake.
4. Run that repository's gate, `nix run .#gate`.
5. Commit there with `/commit`.

## Try it from this project

Give the checkout to one command in place of the pinned input:

```
nix build .#agent-files --override-input <input> path:<absolute path of the checkout>
```

Read the result to see the files a session will get. The project's
lock file does not change. A changed check or formatter takes the
same argument on `nix flake check` or `nix fmt`.

A changed skill, rule or hook reaches a session only when the session
starts, because the files are bound at the start. Tell the user to
start the next session with the same override to work with the
change.

## Pin the branch

A pin makes the change part of this project: the lock names the
commit, so every machine and CI get the same files. It needs the
framework branch on the remote.

1. Push the framework branch. A push is the user's call, so ask first
   unless they asked for it. If you work in a clone that ends with
   the session, say that the change is lost without the push.
2. Pin the branch in this project:

   ```
   nix flake lock --override-input <input> <URL of the input, with the branch>
   ```

3. Run this project's gate.
4. Commit the lock file as one commit of its own.

A rebase of the framework branch can remove the pinned commit. Pin
again after one.

## Finish

Merging the framework branch is the user's decision. Tell them the
branch name, what changed, and whether this project's lock names the
branch. Once it is merged and pushed, run `nix flake update <input>`
and commit the lock file.

If the user decides against the change, run `nix flake update <input>`
when the lock names the branch.
