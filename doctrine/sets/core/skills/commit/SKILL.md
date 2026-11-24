---
name: commit
description: Commit finished work as small atomic commits with messages that pass gitlint. Use as soon as a change is finished and its checks pass, and whenever the user asks to commit.
---

# Commit

Read `.claude/project.md` first. It names the title prefixes this
project uses.

## When to commit

Commit as soon as one change is finished: it builds, its tests pass,
and it does one thing. Do not wait for the whole task. A finished
change that sits uncommitted gets mixed with the next one, and the two
can no longer be told apart.

Never commit on the review base branch. Make a topic branch first.

## One commit, one change

A commit is atomic when it can be described without the word "and",
and when reverting it removes exactly one behaviour.

1. Run `git status` and `git diff`. Group the changes by purpose, not
   by file.
2. For each group, stage only its changes and commit.
3. After the last commit `git status` is clean, or what remains is
   named to the user as left out on purpose.

Stage by name with `git add <file>`. Do not use `git add -A` or
`git add .`: they pick up files nobody looked at.

When one file holds changes for two commits, stage by hunk without
the interactive prompt:

```
git diff -- <file> > /tmp/change.patch
# delete the hunks that belong to the other commit
git apply --cached /tmp/change.patch
git diff --cached        # confirm what is staged
```

If two changes share a hunk and cannot be separated, they are one
commit. Say so in the message.

A pure move or rename is its own commit, with no edits mixed in, so
the edit that follows has a diff a reader can check.

## Size

Above about 200 changed lines, look for a seam before committing:

- a move or rename, then the change
- a new helper, then its first use
- an interface, then each implementation
- generated or vendored files, apart from the hand-written ones

Name the seam you cut along in the first commit's body. If there is
no seam, keep one commit and say why it is large. Do not split a
change so that a commit in the middle fails to build.

## Message

```
prefix: Capitalised summary of the change

- why the change was needed, with the fact that shows it
- what is different now, when the title does not already say it
```

- The prefix is the area the commit touches, from the project facts.
  It is never the kind of change: no `fix:`, `feat:` or `chore:`.
  Several prefixes may nest, as in `area: part: Summary`.
- The summary is an imperative phrase of at most 72 characters in
  total with the prefix, with no trailing period.
- The body is a list of `- ` bullets, wrapped at 72 characters, with
  continuation lines indented two spaces. A title that says it all
  needs no body.
- A bullet states a reason or a consequence. It does not list the
  files touched or repeat the diff.
- The message must stand on its own later. Do not refer to a plan, a
  step number, a review round or a conversation.
- No emoji and no `Signed-off-by`.

Pass the message through a quoted heredoc so backticks and quotes
arrive unchanged:

```
git commit -F - <<'EOF_MSG'
prefix: Summary

- reason
EOF_MSG
```

## After committing

Run `nix run .#gitlint` to lint the branch's messages. Fix a failing
message with `git commit --amend` when it is the last commit. For an
older one, tell the user which commit fails and why; do not rewrite
history that is already pushed without being asked.

Do not push unless the user asked for it.
