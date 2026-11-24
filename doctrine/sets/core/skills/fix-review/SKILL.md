---
name: fix-review
description: Act on review findings for the current branch. Fixes what blocks a merge, folds each fix into the commit that introduced the problem, and leaves the rest. Use after a branch review, or when the user pastes review comments and asks to address them.
---

# Fix review

The findings come from `/review-branch`, from a reviewer's comments,
or from the user. Your job is to make the branch mergeable, not to
act on every remark.

## Before you start

Read `.claude/project.md`. You need the review base and how to run
`git absorb`.

1. Run `git status --porcelain`. If it prints anything, stop and tell
   the user. The steps below stage everything, so work that is not
   part of the fixes would be folded into old commits.
2. Resolve the base as `/review-branch` does: the
   `branch.<current branch>.reviewBase` git config first, then the
   project fact. Run `git merge-base <base> HEAD` and keep the hash.
   Use that literal hash from here on. A branch name can move while
   you work; a hash cannot.
3. Note the current tip with `git rev-parse HEAD`, so the user can
   return to it.

## Decide per finding

Severity decides the action. Do not weigh each finding from zero.

| Finding | Action |
|---|---|
| Important | Fix it. |
| Nit | Fix it only if the file is already open for an important fix. Otherwise leave it. |
| Pre-existing | Name it in the report and leave it. It belongs on its own branch. |
| About prose: wording of a comment, a message or a document | Reject, unless the text states something false or the user asked for it. |
| No severity given | Sort it yourself with the definitions in `/review-branch`, then act as above. |

Check an important finding against the code before you fix it. A
finding can be wrong. If it is, do not change the code: say what you
checked and why the finding does not hold.

When a finding is right but the suggested fix is not, fix the cause
your own way and say so.

Do not widen a fix. Code next to the finding that you would have
written differently is not a finding.

## Fix and fold

1. Make all the fixes in the working tree.
2. Run `nix run .#gate`, alone on its line. Read a failed step with
   `nix run .#gate -- log <name>` and fix it, until the gate passes.
3. Stage everything with `git add -A`. The tree was clean when you
   started, so every change is one of your fixes.
4. Run the project's `git absorb` command with
   `--base <merge-base hash> --and-rebase`. It finds, for each staged
   hunk, the branch commit that last touched those lines, and folds
   the hunk into it.
5. Run `git status`. Hunks that are still staged had no single commit
   to go to: new code, or lines no branch commit touched. Commit
   them with `/commit` as their own change.
6. Run `git log --oneline <merge-base hash>..HEAD`. No title may
   start with `fixup!` or `squash!`. If one does, the rebase did not
   finish; resolve it before going on.
7. Run the gate once more on the rewritten branch.

If the rebase stops on a conflict, resolve it only when the right
result is plain. Otherwise run `git rebase --abort`, return to the
noted tip, and commit the fixes as ordinary commits instead.

Do not push. A rewritten branch needs a force push, and that is the
user's call.

## Done

Done means no important finding is left open. It does not mean every
finding was acted on.

Report in this form:

```
Fixed
1. <finding>: what changed, folded into <short hash> <title>

Rejected
1. <finding>: why it does not hold

Left
1. <finding>: nit in an untouched file | pre-existing | prose

Gate: passed
Previous tip: <hash>
```

If an important finding could not be fixed, say so in the first line
of the report, before the lists.
