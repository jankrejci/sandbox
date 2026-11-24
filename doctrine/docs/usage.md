# Using the doctrine in a project

This page is for a project that wants the shared skills, rules and
checks. `examples/minimal/` holds a complete flake to copy from.

## Set up

1. Add the input to the project's `flake.nix`:

   ```nix
   inputs.doctrine = {
     url = "github:jankrejci/skills";
     inputs.nixpkgs.follows = "nixpkgs";
   };
   ```

2. Call `mkDoctrine` once per system and expose what it returns:

   ```nix
   doctrine = inputs.doctrine.lib.mkDoctrine {
     inherit pkgs;
     root = ./.;
   };

   apps = doctrine.apps // { /* the project's own */ };
   # The gate builds every entry here, the project's own included.
   checks = doctrine.checks // { /* the project's own */ };
   ```

3. Run `nix run .#sync-doctrine`.
4. Fill in `.claude/project.md`, which the sync wrote as a template.
   The check `doctrine-setup` fails while a `<fill in>` is left.
5. Commit everything the sync wrote. The files must be tracked by git
   before the flake can see them.
6. Run `nix run .#gate`. It must pass before a merge.

## What the agent sees

Nothing has to be added to the project's `CLAUDE.md` for the agent to
find the shared files:

- Claude Code reads every skill under `.claude/skills/` at the start
  of a session and offers it by name, such as `/commit`.
- It loads a rule under `.claude/rules/` in every session, or, for a
  rule scoped to paths, when it works on a matching file.
- The synced rule `doctrine.md` loads in every session. It tells the
  agent that the shared files are copies, where the project facts
  are, which skills make up the workflow, and to use
  `/update-doctrine` to change a shared file.

Keep the project's `CLAUDE.md` for what only the project knows: how to
build, test and verify. Do not repeat the skills there.

## Arguments of `mkDoctrine`

| Argument | Default | Meaning |
|---|---|---|
| `pkgs` | required | The package set to build the apps and checks with. |
| `root` | required | The project's source tree, normally `./.`. |
| `sets` | `{ }` | The sets to sync besides `core`, each with its paths. |
| `exclude` | `[ ]` | Synced paths the project owns; see below. |
| `gate` | `{ }` | The steps of the project, the dev shell and the nix arguments of the gate; see below. |
| `minFiles` | `1` | The fewest instruction files `instruction-paths` must find. |
| `maxLines` | `200` | The most lines `CLAUDE.md` may have. |

## What it returns

| Output | Use |
|---|---|
| `apps.sync-doctrine` | `nix run .#sync-doctrine` copies the pinned files into the checkout. |
| `apps.gitlint` | `nix run .#gitlint [-- <base>]` lints the commit messages of the branch. |
| `apps.gate` | `nix run .#gate` runs every check in one run; see below. |
| `packages` | The three apps as packages, for a dev shell or `nix build`. |
| `checks.doctrine-drift` | Fails when a synced file differs from the pinned one. |
| `checks.doctrine-setup` | Fails when `.claude/project.md` lacks a fact or the value of one, or when `.claude/settings.json` does not run a synced hook. |
| `checks.instruction-paths` | Fails when `CLAUDE.md` or a file under `.claude/` names a path that does not exist. |
| `checks.claude-md-limit` | Fails when `CLAUDE.md` has more than `maxLines` lines. |
| `files` | The tree the sync copies, for inspection. |

## The gate

`nix run .#gate` is the one command that must pass before a merge. A
run has these parts:

| Part | What it does |
|---|---|
| The checks | The gate evaluates the flake once. It builds every entry of `checks` that is not in the store, in one parallel build. A failed check does not stop the other checks. |
| `flake-eval` | Evaluates every other output of the flake. |
| `commit-messages` | Lints the commit messages of the branch. |
| One step for each `gate.steps` entry | Runs the command of the project. |

A run prints its progress, with the time of each line:

```
gate: commit 201e41a00d5f
[0:00] running flake-eval
[0:12] evaluated 13 checks
[0:13] 4 of 13 checks are already in the store
[0:13] building 9 checks
[0:21] passed  nixfmt
[0:29] FAILED  shellcheck
[0:49] ... building gate-test
[0:52] passed  gate
[0:52] passed  flake-eval
[0:52] running commit-messages
[0:53] passed  commit-messages

  passed   flake-eval
  FAILED   shellcheck
  passed   commit-messages
checks: 4 cached, 8 built, 0 building, 0 queued, 1 failed
gate: FAILED: 1 of 15 failed in 53 s; read one with `nix run .#gate -- log <name>`
```

- A check has a line when its build ends. The gate prints the text of
  each error that nix reports.
- The gate prints a line after 20 seconds of silence. The line names
  the builds that are open, or the step that runs.
- The table at the end shows each check that failed and every step.
  The line `checks:` counts every check.

The gate keeps the result and the logs. Do not pipe the output and do
not cut it down. Use these commands:

```
nix run .#gate                 # run the gate
nix run .#gate -- status       # print the table of the newest run
nix run .#gate -- log <name>   # print the log of one check or step
```

- The gate runs on the tree as it stands, so it serves before a
  commit as well. Its first line says when the tree had uncommitted
  changes and names the untracked files, which a flake cannot see.
  `status` marks a run as stale once the tree has changed.
- The newest run of a worktree is kept in its git directory. Nothing
  is written to the checkout.
- The gate runs the caller's `nix`, from the top of the checkout.

A project adds a check in the usual way, as an entry of its flake's
`checks`. The gate builds every entry, so nothing is listed twice. A
step that cannot run in a build, because it needs the git history or
the network, is given to `mkDoctrine`:

```nix
gate.steps = {
  licences = "bash tools/check-licences.sh";
};
```

A step is a shell command. It runs after the checks and fails the
gate when it exits with an error. Its name can hold letters, digits,
`.`, `_` and `-`. It must differ from the name of every check and
from `flake-eval` and `commit-messages`. The gate refuses to start
with a name it cannot use.

### A long run

A build of many small derivations can take a long time. The gate
prints a line for each build that ends, with the count of the builds
that are done:

```
[4:12] finished serde-1.0.219 in 9 s, 41 of 230 builds
[4:35] ... building tokio-1.44.1, hyper-1.6.0 and 6 more
```

- To watch a run, start it in a second terminal, or let the agent
  start it in the background and open that shell.
- To read a run from another terminal, use
  `nix run .#gate -- status`.

Two more arguments of `gate` change how a run starts:

```nix
gate = {
  # Enter this dev shell of the flake first. The run then uses the
  # tools of the project.
  devShell = "default";
  # Pass these arguments to each nix command of the run.
  nixArguments = [
    "--max-jobs"
    "8"
    "--option"
    "allow-unsafe-native-code-during-evaluation"
    "true"
  ];
};
```

### The hook

The synced hook `.claude/hooks/gate_invocation.py` holds an agent to
the three forms above. It refuses a gate that is piped, chained with
`&&`, redirected or run from another directory, and it prints the
forms when it does. Other commands pass untouched. The hook reads the
command as a shell does, so a gate that is only named in a quoted
argument, a comment or a here-document passes. It does not see a gate
inside `bash -c`, `eval` or a script file.

The hook runs only when the project's settings run it. The sync
writes `.claude/settings.json` with this entry when the project has no
settings yet:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "<python3> \"$CLAUDE_PROJECT_DIR/.claude/hooks/gate_invocation.py\""
          }
        ]
      }
    ]
  }
}
```

`<python3>` is the full path of the Python interpreter in the nix
store, taken from the `pkgs` that the project gives to `mkDoctrine`.
The agent starts a hook outside nix, where no `python3` may be on the
path, so the entry names the interpreter itself.

A project with its own settings adds the entry by hand. The path of
the interpreter also changes when the project updates `nixpkgs`, and
the entry must then change with it. In both cases `doctrine-setup`
fails and prints the command to set.

A project that has a gate of its own lists the hook in `exclude`.

## Sets and paths

`core` is always synced. It holds the workflow skills, the gitlint
rules, the gate hook and the rule that applies `/simple-english` to
documentation files. Any other set is synced only when the project
names it:

```nix
sets = {
  rust = { };
  firmware.paths = [ "firmware/**/*.rs" ];
};
```

`paths` are the globs the rules of a set apply to. The project gives
them because only the project knows its layout: where the firmware
is, and where the tooling is that the firmware rules must leave
alone. `mkDoctrine` writes the paths into the header of each synced
rule.

- A set with a default scope takes `{ }`.
- A set without one fails the evaluation until `paths` is given, and
  the error names the argument.
- An unknown set name fails the evaluation and lists the sets that
  exist.

After changing `sets` or `paths`, run the sync again.

The sets today:

| Set | Holds | Paths |
|---|---|---|
| `core` | The workflow skills, `simple-english`, the gitlint rules, the gate hook, the rules `doctrine` and `prose`. | None to give. |
| `comments` | The rule for code comments. | Required: the globs of the project's code, such as `"src/**/*.c"`. |
| `shell` | The rule for shell scripts. | `**/*.sh` and `**/*.bash`, unless the project gives its own. |
| `python` | The rule for Python. | `**/*.py`, unless the project gives its own. |

## What the sync writes

| In the project | From |
|---|---|
| `.claude/skills/` | the skills of each set |
| `.claude/rules/` | the rules of each set, with the project's paths |
| `.claude/hooks/` | the hooks of each set |
| `.gitlint`, `.gitlint-rules/` | the gitlint rules |
| `.claude/doctrine.lock` | the manifest: each synced file and its hash |
| `.agents/skills` | a link to `.claude/skills`, for other agent CLIs |
| `.claude/project.md` | a template, only when the file is missing |
| `.claude/settings.json` | the entries that run the synced hooks, only when the file is missing |

The sync overwrites and removes only files listed in the manifest. A
skill, rule or other file the project wrote itself is never touched.

## Project facts

`.claude/project.md` belongs to the project. The template holds
`<fill in>` for each value, and the notes in it say what to write. The
skills read these four lines from it:

| Fact | Meaning |
|---|---|
| Review base | The branch a topic branch is reviewed against. |
| Git absorb | How to run `git absorb`, with a shell wrapper if needed. |
| Title prefixes | The areas a commit title may start with. |
| Architecture docs | The directory of design documents, or `none`. |

One branch can override the review base with
`git config branch.<name>.reviewBase <ref>`.

## Update to a newer doctrine

```
nix flake update doctrine
nix run .#sync-doctrine
git add -A
```

Review the diff as any other change, then commit it.

## Change a shared file while working in a project

A synced file is a copy, so the change is made in a local checkout of
this repository and synced into the project to try it:

1. In the checkout, make a branch, edit under `sets/`, run the sync
   and the gate there, and commit.
2. In the project, sync from that checkout:

   ```
   nix run .#sync-doctrine --override-input doctrine git+file://<absolute path of the checkout>
   ```

3. Carry on with the project work. Until the branch is merged, keep
   the synced changes out of the project's commits. The
   `doctrine-drift` step of the gate fails until then.
4. After the branch is merged and pushed, run
   `nix flake update doctrine`, sync, and commit the lock file with
   the synced files.

To keep the change in the project before the branch is merged, pin
the branch in place of step 3:

1. Push the branch of this repository.
2. In the project, pin it and sync:

   ```
   nix flake lock --override-input doctrine <URL of the input, with the branch>
   nix run .#sync-doctrine
   ```

3. Commit the lock file with the synced files. The gate passes, and
   CI can fetch the pinned commit.

A rebase of the branch can remove the pinned commit. Pin again after
one.

One agent can do all of this from the project when it has access to
the checkout, for example with `claude --add-dir <checkout>`. An agent
that sees only the checkout of the project, as in a sandbox, clones
this repository into its home directory and pushes a branch from
there. The `update-doctrine` skill holds the procedure.

## Own a synced file

To keep a project's own version of a file the doctrine also provides,
list its path:

```nix
exclude = [ ".claude/skills/commit/SKILL.md" ];
```

The sync then leaves that path alone and the drift check ignores it.
A path that the doctrine does not provide fails the build, so a typo
is caught. Prefer changing the shared file when the change would help
every project.

## When something stops

| Message | Cause | Fix |
|---|---|---|
| `edited by hand since the last sync` | A synced file was changed in the project. | Restore it with `git checkout`, or move the change to the doctrine repository, or add the path to `exclude`. |
| `exists and was not written by the sync` | The project already has a file of that name. | Delete it if the shared one replaces it, or add the path to `exclude`. |
| `differs:` or `missing:` from `doctrine-drift` | The synced files are older than the pinned doctrine. | Run the sync and commit. |
| `stale: .claude/doctrine.lock` | The set list or the paths changed without a sync. | Run the sync and commit. |
| `lacks the fact` | `.claude/project.md` misses one of the four lines. | Add the line; write `none` when it does not apply. |
| `has no value for the fact` | A line of `.claude/project.md` still holds `<fill in>` from the template. | Write the value; write `none` when it does not apply. |
| `does not exist` from `instruction-paths` | An instruction file names a path that was moved or deleted. | Correct the path in that file. |
| `settings.json does not run` the hook | The settings lack the hook entry, or the entry names another interpreter than the pinned `nixpkgs` gives. | Set the command that the message prints, in the entry shown under "The hook". |
| `gate: STALE` from `status` | The tree changed after the run. | Run the gate again. |
| `gate-invocation: refused` | A gate command was piped, chained or redirected. | Run the gate alone on its line. |
