---
name: review-branch
description: Review the current branch against its base before a merge. Runs the gate, a code review and an architecture check, and reports findings by severity. Use when the user asks for a branch review or asks whether a branch is ready to merge.
---

# Review branch

You coordinate the review. You do not read the diff yourself: each
part below runs on its own and you merge what comes back. That keeps
your context for judging the findings.

## Facts

Read `.claude/project.md` first. You need the review base and the
architecture docs.

The base is the first of these that is set:

1. `git config branch.<current branch>.reviewBase`
2. the review base in the project facts

Resolve it once with `git merge-base <base> HEAD` and use that hash in
every step. If no base is set, stop and ask. If the merge base equals
`HEAD`, there is nothing to review; say so and stop.

A fact that is missing or `none` is a skipped step. Name the skipped
step in the report. Do not guess a value.

## Run

Start all three at once.

1. **Gate.** Run `nix run .#gate` in the background, alone on its
   line. It builds every check of the project and lints the commit
   messages. It is the slowest part, so start it first. Its first
   line must not say `with uncommitted changes`: a review is of the
   commits, so stop and tell the user when it does.
2. **Code review.** Run the built-in `/code-review` in a subagent,
   against the merge-base hash. Ask for findings with file, line and a
   concrete failure.
3. **Architecture.** Only when the project names architecture docs.
   Give a subagent the docs directory and the merge-base hash. It
   reads the documents that cover the changed areas and reports where
   the branch contradicts a documented decision, and where the branch
   changes a decision without changing its document.

Wait for every part. Do not report while the gate is still running.
The gate prints its progress, each failure and a table at the end.
`nix run .#gate -- status` prints the table again, and
`nix run .#gate -- log <name>` prints the log of one check or step. Read the log of each failed step; do not run its command
yourself.

## Judge the findings

Sort each finding into one group:

- **Important**: the branch must not merge with it. Wrong behaviour,
  lost data, a failing gate step, a contradicted design decision.
- **Nit**: correct but could be better. Worth fixing only when it is
  cheap.
- **Pre-existing**: true, but the code was already like that before
  the branch. Find out with `git blame` or by looking at the merge
  base, not by guessing.

Then drop:

- anything the gate already enforces. If the formatter, the linter or
  a test fails, the gate line says it once; do not repeat each line
  as a finding.
- a finding with no concrete failure: no input, no state, no reader
  it would mislead.
- duplicates. Keep the report with the better evidence.
- nits past the fifth. Keep the five that matter most and give the
  count of the rest.

Read the code around an important finding before you report it. A
finding you could not confirm is reported as unconfirmed, or dropped.

## Report

```
## Review of <branch> against <base> (<short hash>)

Gate: passed | failed: <the failed steps>
Architecture: no conflict | <count> findings | skipped: no docs

### Important
1. `file:line`: what is wrong, and what input or state shows it.

### Nit
1. `file:line`: what to change.

### Pre-existing
1. `file:line`: one line.

Merge-ready.
```

- Leave out a group that is empty.
- The last line is `Merge-ready.` only when the gate passed and there
  is no important finding. Otherwise it is
  `Not merge-ready: <count> important.`
- A skipped step does not block `Merge-ready.`, but its line in the
  header stays.

Do not fix anything. Fixing is the job of `/fix-review`.
