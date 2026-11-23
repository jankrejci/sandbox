# Rebase operations without an editor

An interactive rebase opens an editor, which an agent cannot use.
Each recipe below gets the same result with plain commands. `<base>`
is the merge-base hash, never a branch name.

Before any of them, set this for the session so that no editor opens:

```
export GIT_EDITOR=true
```

## Squash a commit into an earlier one

Turn the correcting commit into a fixup of its target, then let the
rebase move and fold it.

When the correcting commit is the tip:

```
git reset --soft HEAD~1
git commit --fixup=<target hash>
GIT_SEQUENCE_EDITOR=true git rebase -i --autosquash <base>
```

When it is in the middle, rewrite the todo list. This folds
`<fix hash>` into `<target hash>`, keeping the target's message:

```
GIT_SEQUENCE_EDITOR="sed -i -e '/^pick <fix short hash> /d' \
  -e '/^pick <target short hash> /a fixup <fix short hash>'" \
  git rebase -i <base>
```

Use the short hashes exactly as `git rebase -i` prints them. Check
with `git log --oneline <base>..HEAD` that the count dropped by one.

## Reword a commit

For the tip:

```
git commit --amend -F - <<'EOF_MSG'
area: New title

- reason
EOF_MSG
```

For an older commit, stop the rebase there, amend, and continue:

```
GIT_SEQUENCE_EDITOR="sed -i 's/^pick <short hash> /edit <short hash> /'" \
  git rebase -i <base>
git commit --amend -F - <<'EOF_MSG'
area: New title
EOF_MSG
git rebase --continue
```

## Reorder commits

Write the wanted order to a file, oldest first, one `pick <hash>` per
line, and use it as the todo list:

```
GIT_SEQUENCE_EDITOR="cp /tmp/todo.txt" git rebase -i <base>
```

Every commit of the branch must be in the file. A commit left out is
dropped.

## Split a commit

```
GIT_SEQUENCE_EDITOR="sed -i 's/^pick <short hash> /edit <short hash> /'" \
  git rebase -i <base>
git reset HEAD~1
# stage and commit the first change, then the second
git rebase --continue
```

Stage each part by file or by hunk, as `/commit` describes.

## Drop a commit

```
GIT_SEQUENCE_EDITOR="sed -i '/^pick <short hash> /d'" git rebase -i <base>
```

## When something goes wrong

- A stopped rebase: `git status` says why. `git rebase --abort`
  returns to the state before the rebase.
- A finished rebase with the wrong result:
  `git reset --hard cleanup-backup`.
- Never continue past a conflict by taking one side wholesale. Read
  both sides, or abort.
