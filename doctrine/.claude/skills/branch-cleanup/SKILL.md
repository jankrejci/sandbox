---
name: branch-cleanup
description: Tidy the commit history of the current branch before a merge. Squashes commits that only correct earlier ones, rewords unclear messages and reorders where it helps, without changing the final tree. Use when the user asks to clean up, squash or tidy a branch.
---

# Branch cleanup

The goal is a history a reader can follow: each commit is one change,
and no commit undoes or corrects an earlier one. The goal is not the
smallest number of commits.

## Before you start

Read `.claude/project.md` for the review base.

1. `git status --porcelain` must print nothing. If it does, stop.
2. Resolve the base: the `branch.<current branch>.reviewBase` git
   config first, then the project fact. Keep the hash from
   `git merge-base <base> HEAD` and use it in every command.
3. Save the tip: `git branch -f cleanup-backup HEAD`. Tell the user
   the name.
4. If the branch is pushed and others may have based work on it, ask
   before rewriting.

## Read once

Read the whole branch one time:

```
git log -p --reverse --stat <merge-base hash>..HEAD
```

Take everything you need from this one read. Do not go back commit by
commit with `git show`; that reads the same diffs twice and fills
your context.

While reading, note for each commit: what it changes in one phrase,
which files it touches, and whether a later commit changes the same
lines again.

## Decide

Keep is the default. A commit stays as it is unless one of the rows
below applies, and each decision names the evidence for it.

| Action | When | Evidence to name |
|---|---|---|
| Squash into an earlier commit | It only corrects that commit: a typo, a missed file, a failing build, a review fix. | The lines both commits touch. |
| Squash two commits together | Neither builds or makes sense without the other. | What breaks in the first alone. |
| Reword | The title does not match the diff, or the message fails gitlint. | The title and what the diff does. |
| Reorder | A commit depends on a later one, or a squash needs the two adjacent. | The dependency. |
| Split | One commit holds two changes that revert separately. | The two changes. |
| Drop | The branch adds something and later removes all of it. | Both commits. |

Not reasons to squash: the commits are small, they touch the same
file, they were made on the same day, or there are many of them.

Show the plan before you rewrite, in this form, and wait for the
user's agreement unless they already told you to go ahead:

```
keep    a1b2c3d area: Title
squash  b2c3d4e area: Fix the typo  -> a1b2c3d  (same lines in file.rs)
reword  c3d4e5f area: wip           -> "area: Add the retry limit"
```

If every commit is `keep`, say so and stop. That is a good result.

## Rewrite

Use the non-interactive recipes in
`.claude/skills/branch-cleanup/reference/rebase-ops.md`. Do one kind
of operation per rebase: squashes first, then reorders, then rewords.
A failed step is then easy to locate.

On a conflict you cannot resolve with certainty, run
`git rebase --abort` and report which step failed. Do not guess a
resolution.

## Verify

1. **Same tree.** `git diff cleanup-backup HEAD` must print nothing.
   Cleanup changes history, never content. If it prints anything,
   run `git reset --hard cleanup-backup` and report.
2. **Touched once.** List the files each commit touches:

   ```
   git log --format='--- %h %s' --name-only <merge-base hash>..HEAD
   ```

   For every file that appears under more than one commit, check that
   the later commit does not rewrite lines the earlier one added. Two
   commits may extend the same file; one may not correct the other.
   A file that fails this is a squash you missed.
3. **Gate.** `nix run .#gate`, alone on its line, passes on the new
   tip. It builds the checks and lints the rewritten messages.

## Report

Give the commit list before and after, one line per action with its
evidence, and the three verification results. Name the backup branch
and say that it can be deleted once the user is satisfied.

Do not push. The rewritten branch needs a force push, and that is the
user's call.
