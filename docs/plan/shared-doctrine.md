# Plan: one repository for the shared agent doctrine

Every project uses the same four workflow skills (`commit`,
`fix-review`, `review-branch`, `branch-cleanup`), the same gitlint
rules, and a few of the same path-scoped rules and checks. Today each
project carries its own copy, and the copies drift. This repository
will hold one copy, as a flake a project imports and syncs into its
own `.claude/`.

Delete this file when the work lands.

## Status

The branch `jkr/init` holds steps 1 to 5 and step 7 of the list
below, and more than the first plan named: the gate, its hook and
three rule sets. The gate passes on the tip of the branch. The branch
is not pushed.

| Part | State |
|---|---|
| Scaffold, gitlint, checks, skills, `mkDoctrine`, self-host, example | Done. |
| The gate and its hook | Done. Not tried on a large build. |
| Sets `comments`, `shell`, `python` | Done, and turned on in this repository. |
| Sets `rust`, `nix`, `firmware`, `pcb` | Not started. |
| Rules `branching` and `named-constants` in `core` | Not started. |
| A first project that consumes the doctrine | Not started. |
| The findings of the second review | Fixed. |
| A local checkout for the gate, the gate as a fact, the removal check | Planned. See "Three repositories". |
| The `checks` repository | It holds `mkChecks`, and this repository uses it. Coverage is not started. |

## Written from scratch

Decided: nothing is copied. The existing copies of these skills trace
back to a work repository under an employer's copyright, so no text
from any of them enters this one. Every skill, rule, nix file and
script here is written new from "What each part does" below,
without the older copies open, and no file carries a foreign header.

What is taken from the projects is facts, not text: the commit title
format seen in `git log`, the project facts in the table below, and
the behaviour each part is meant to have.

The rules for shell and for Python follow two public style guides and
the typing pages of the Python documentation. The text of each rule
is new. A file under `sets/` does not name its source, because that
text names no company.

## What a project gets

One function, `lib.mkDoctrine`, called from the project's flake:

```nix
doctrine.lib.mkDoctrine {
  inherit pkgs;
  root = ./.;
  sets = {
    comments.paths = [ "src/**/*.rs" ];
    shell = { };
  };
  gate.steps.licences = "bash tools/check_licences.sh";
}
# => {
#   apps.sync-doctrine   # copy the pinned files into the checkout
#   apps.gitlint         # lint <base>..HEAD with the pinned gitlint
#   apps.gate            # run every check in one run
#   packages             # the three apps, for a dev shell
#   checks.doctrine-drift
#   checks.doctrine-setup
#   checks.instruction-paths
#   checks.claude-md-limit
# }
```

The synced files are committed in the project. That is deliberate:
a fresh clone, CI, a sandboxed session and a second agent CLI all see
them with no install step, and a bump is a reviewable diff. The pin is
the project's `flake.lock`.

A Claude Code plugin was the alternative. It was not chosen because it
lives in the user's config and not the repository, it renames the
skills (`/plugin:commit`), and it cannot carry the gitlint rules or the
nix checks. The layout below keeps `skills/` in the shape a plugin
expects, so a plugin manifest can be added later without moving files.

## Sets

| Set | Contents | State |
|---|---|---|
| `core` | Skills `commit`, `fix-review`, `review-branch`, `branch-cleanup` with `reference/rebase-ops.md`, `simple-english`, `skill-from-sessions`, `update-doctrine`. Rules `doctrine` and `prose`. The gate hook. `.gitlint` and `.gitlint-rules/`. | Done. The rules `branching` and `named-constants` are not written. |
| `comments` | The rule for code comments: a comment states a reason the code cannot, once, at the item it belongs to. The project gives the paths of its code. | Done. |
| `shell` | The rule for shell scripts, after the Google Shell Style Guide: when shell is the right tool, layout, names and the language forms to use. | Done. |
| `python` | The rule for Python, after the Google Python Style Guide and the typing best practices of the Python documentation: types on everything, records and enums, errors, imports. | Done. |
| `rust` | Rules for Rust sources: `mutexes`, `new-crates`. | Not started. |
| `nix` | Rules for `.nix` files, where the core rules speak of generated shell. | Not started. |
| `firmware` | Embedded Rust conventions common to embassy projects. What is specific to one project stays there. | Not started. |
| `pcb` | KiCad rules and a review skill, once a project has them working. | Later. |

A set is a directory. `core` is always synced. A project names the
other sets it wants and gets only those. A file a project owns and the
sync did not write is never touched.

The paths a set's rules apply to belong to the project, because only
the project knows where its firmware ends and its tooling begins. A
set has a default scope in its `set.nix`, or none, and then the
project must give `sets.<name>.paths`. `mkDoctrine` writes the paths
into the header of each rule it syncs, and the drift check compares
against the same rendered files.

A set holds rules, skills and hooks today. It does not hold checks.
The Rust work in "Open" below needs a set that can also add checks.

## Project facts

The skills differ between projects in four facts and nothing else.
They move out of the skill text into one file the project owns,
`.claude/project.md`, which every skill reads first:

| Fact | One project | Another |
|---|---|---|
| Review base | `origin/master` | `origin/main` |
| How to run `git absorb` | `nix develop .#cross -c git absorb` | `nix develop -c git absorb` |
| Commit title prefixes | `ci:`, `nix:`, a crate name … | `firmware:`, `pcb:`, `flake:`, `docs:` … |
| Architecture docs for review | `docs/`, with a routing table | none yet |

The per-branch override `branch.<name>.reviewBase` stays as it is. A
missing fact is a stated skip, not a guess: with no architecture docs,
`review-branch` says it ran no architecture check.

`sync-doctrine` writes a template `project.md` only when none exists.
The `doctrine-setup` check reads the names of the facts from the
template. It fails on a project file that lacks one of them.

## The gate

The command that must pass before a merge is not a project fact. It
is `nix run .#gate`, which `mkDoctrine` returns, so every project
runs its checks the same way. The purpose is one run that a person
can watch, with nothing piped and nothing cut down.

- The gate evaluates the flake once into a plan. It gives every check
  that is not in the store to one `nix build --keep-going`. A failed
  check does not stop the other checks.
- It prints a line for each build that ends, with the count of the
  builds that are done. It prints the text of each error. After 20
  seconds of silence it names the builds that are open.
- It lints the commit messages and runs the steps of the project.
  A project adds a check to its flake, or a step through
  `gate.steps`.
- It runs on the tree as it stands. The first line says if the tree
  had uncommitted changes. A run is stale after the tree changes.
- It keeps the newest run in the git directory of the worktree.
  `status` prints the table of that run, and `log <name>` prints the
  log of one check or step.
- `gate.nixArguments` passes arguments to each nix command of a run.
  `gate.devShell` names a dev shell that a run enters first.
- A synced hook refuses a gate command that is piped, chained or
  redirected. The setup check fails until the settings of the project
  run the hook.

The runner is Python, because it follows the event stream of nix and
keeps state. The hook is Python too, because it has to read a shell
command with its quotes, comments and here-documents. The agent starts
it outside nix, so the settings entry names the interpreter by its
path in the nix store.

## What each part does

- **`commit`**: atomic commits with chunk staging and the gitlint
  message format; commits as soon as a change is finished; splits a
  commit past about 200 changed lines along named seams.
- **`fix-review`**: severity decides the action. Important is fixed, a
  nit is fixed only in a file already open, pre-existing is named and
  dropped. Prose findings are rejected by default. Refuses a dirty
  tree, runs the gate on the fixes, then stages all and runs
  `git absorb` against a literal base hash. Done means no important
  finding.
- **`review-branch`**: reads no diff itself. Runs the gate in the
  background, the built-in `/code-review`, and an architecture agent
  when the project has architecture docs. Output is Important / Nit /
  Pre-existing with at most five nits and a `Merge-ready.` line. Does
  not report what a check already enforces.
- **`branch-cleanup`**: one `git log -p` read feeds the analysis; keep
  is the default and every squash names its evidence; ends with a
  touched-once check.
- **`update-doctrine`**: changes a shared file from inside a project,
  in a local checkout of this repository, and syncs the change into
  the project to try it.
- **`simple-english`**: a controlled language for new prose. It fixes
  two kinds of passage with a word limit each, three modal verbs, the
  simple tenses and one term for one meaning. It ends with a check
  on the finished text.
- **`prose` rule**: applies `simple-english` to documentation files
  without a request.
- **`comments` rule**: a comment states a reason the code cannot
  state, once, at the item it belongs to, in at most two sentences.
- **`shell` rule**: says first when shell is the wrong tool, then
  gives the layout, the names and the language forms.
- **`python` rule**: types on each parameter and return value,
  records and enums, narrow error handling, one line of docstring.
- **`skill-from-sessions`**: mines the user's own messages in past
  transcripts for repeated instructions and drafts skills for approval.
- **gitlint**: title format, banned words, body line length, the body
  rules in `body_rules.py`.
- **`gitlint` app**: lints `<base>..HEAD` with the flake-pinned
  gitlint, so review and CI run the same linter.
- **`gate` app**: see "The gate".
- **`instruction-paths` check**: fails when a backticked path in
  `CLAUDE.md` or `.claude/**/*.md` names a file that does not exist,
  or when fewer than a minimum number of files were scanned.
- **`claude-md-limit` check**: fails when `CLAUDE.md` passes 200
  lines.
- **`doctrine-drift` check**: fails on a synced file in the project
  that differs from the pinned copy.
- **`doctrine-setup` check**: fails on a missing fact, on a fact
  with no value, and on settings that do not run a synced hook.

This repository also has checks of its own. `treefmt` runs `nixfmt`,
`shellcheck` and `ruff` on each file, and comes from the `checks`
repository. `mypy` type-checks each Python file. The tests are in
`tests/default.nix`: `gate` runs the gate against a stand-in for nix,
and `hook` runs the hook on commands.

## The gitlint rules

One rule set, written new:

- Title: `prefix: Capitalised title`, a length limit, no trailing
  period.
- `ignore-fixup-commits=false` and `ignore-squash-commits=false`, with
  `fixup!` and `squash!` as banned title words, so a leftover fixup
  fails the lint.
- The banned-word check runs over every colon-separated prefix and not
  only the first.
- No emoji, over the wide range.
- No `Signed-off-by`.
- Body line length, and the body shape in `body_rules.py`.
- No reference to a plan in a message.

The plan-reference rule conflicts with a workflow that commits a plan
and then cites it. The convention that resolves it: plans live in
`docs/plan/` and are deleted when the work lands, as this file is.

## Layout

```
flake.nix
ruff.toml  mypy.ini          # the lint and type settings for Python
lib/default.nix              # mkDoctrine
lib/render.sh                # one set into the tree the sync copies
lib/sync.py                  # the sync app and its two checks
lib/gate.nix  lib/gate.py    # the gate app
lib/gitlint.nix  lib/gitlint.sh
lib/instruction_paths.py
lib/claude_md_limit.sh
sets/core/skills/<name>/SKILL.md
sets/core/rules/<name>.md
sets/core/hooks/gate_invocation.py
sets/core/gitlint/.gitlint
sets/core/gitlint/.gitlint-rules/body_rules.py
sets/<set>/set.nix           # the default paths of the rules, and the hooks
sets/<set>/rules/<name>.md
templates/project.md
examples/minimal/            # a flake that consumes the lib
tests/default.nix            # the tests, as flake checks
tests/<part>/                # one directory for each tested part
README.md
```

The sync maps `sets/<set>/skills/` to `.claude/skills/`,
`sets/<set>/rules/` to `.claude/rules/`, `sets/<set>/hooks/` to
`.claude/hooks/`, and `sets/core/gitlint/` to the project root. It
also links `.agents/skills` to `.claude/skills` for other agent CLIs.

## How the sync stays honest

- The sync writes a manifest, `.claude/doctrine.lock`, listing each
  file it wrote and its hash. Only files in the manifest are ever
  overwritten or removed.
- A file in the manifest that the project edited by hand makes the
  sync stop and name it. The fix is made here, or the project lists
  the path in `exclude` and the file becomes its own. A path that
  moves to `exclude` after a sync stays in the project as it is.
- `doctrine-drift` compares the manifest files with the pinned input,
  so a stale copy fails the gate and CI.
- This repository consumes itself. Its own `.claude/` is the synced
  `core`, `comments`, `shell` and `python` sets, and its own gate
  runs the four checks.

## Three repositories

Decided: the shared work lives in three repositories. A project takes
each one as a flake input.

| Repository | Holds | State |
|---|---|---|
| `sandbox` | The sandbox that runs the agent. | Exists. |
| doctrine, this one | Skills, rules, the sync, the commit lint, the gate and its hook. | Exists. |
| `checks` | Coverage, the CRAP score, formatters and linters. | Formatters and linters exist. |

Each one has the shape of `mkDoctrine`: one function that takes `pkgs`
and returns `apps` and `checks`.

Three things must be true before a part gets a repository of its own:

1. A project can use the part alone.
2. The part changes for its own reasons.
3. The part meets the rest through an interface that seldom changes.

The gate stays here. The hook, the `doctrine` rule and the skills name
its three forms, so a new form changes all of them in one commit.
`lib/gate.nix` takes only the lint program and the steps. If a project
without an agent needs the gate, the gate can move then.

Every project is a flake. A project without a flake gets nothing from
these repositories, and the owner accepts that.

### The `checks` repository

The repository declares a framework and names no language tool. Each
project adds its own tools and its own rows. Its plan is in that
repository, in `docs/plan/checks.md`, with the coverage and CRAP work
that this file held before.

- `mkChecks` exists. A project gives its formatters and linters as a
  `treefmt-nix` module and gets `nix fmt` and the check `treefmt`.
- This repository is the first user. Its `flake.nix` names `nixfmt`,
  `shellcheck` and `ruff` there. `mypy` stays a plain check, because
  it reads whole programs.
- `lib.mkDoctrine` does not use the `checks` input. A project that
  takes the doctrine needs no such input.
- Each result is a flake check. The gate builds a check of a project
  with no change, so the `checks` repository and the gate share no
  code.

### A layer, not a base

Decided: a project works after it removes any of the three inputs.
Three rules keep that true.

1. A project adds a layer only by a merge:
   `apps = own // doctrine.apps` and
   `checks = own // doctrine.checks`. To remove the layer, delete the
   input and the two merges.
2. The build and the tests of a project are plain flake checks,
   written with the tools of the project. No helper of a shared
   repository stands between them and `nix flake check`.
3. A layer leaves plain data behind. A synced file is an ordinary
   committed file. A baseline is an ordinary file. A formatter setup
   is a `treefmt` configuration that upstream `treefmt-nix` reads with
   no wrapper.

After a project removes the doctrine input, the synced skills, rules
and gitlint files stay and belong to the project. The apps `gate`,
`gitlint` and `sync-doctrine` go, and the four checks go with them.

Two changes make the rule hold by construction. Neither is built.

- The gate command becomes a fact in `.claude/project.md`. The skills
  and the `doctrine` rule read the fact and stop naming
  `nix run .#gate`. A project that leaves the doctrine sets the fact
  to `nix flake check`. This reverses the first sentence of "The
  gate".
- A check here evaluates the example project with the doctrine wiring
  removed. A change that makes the doctrine a base then fails the gate
  of this repository.

### The pin first, a local checkout by choice

Decided: a project uses the pinned commit of each shared repository,
on each machine and in CI. A change to a shared repository reaches a
project through a commit and a new pin. A run then never depends on
the state that a checkout on the disk happens to have.

Decided: no submodules. The lock of the flake holds the commit, as a
submodule does, and a submodule puts the shared repository inside the
tree of each project.

To use a change before the shared repository merges it:

1. Commit the change on a branch of the shared repository and push
   the branch.
2. In the project, pin that branch:
   `nix flake lock --override-input doctrine github:<owner>/<repository>/<branch>`.
3. Run the sync and commit the lock with the synced files. CI can
   fetch the commit, so the project stays green.
4. After the merge, run `nix flake update doctrine` to return to the
   main branch.

A pin of a branch breaks if the branch is rebased, because the commit
can disappear. Pin again after a rebase.

To try a change with no commit, give the checkout to one command:

```
nix run .#sync-doctrine --override-input doctrine git+file://<path of the checkout>
```

- This works today. The lock does not change, so nothing of it
  reaches a commit.
- It is a choice for one command and never the default.
- It reaches only a direct input. For an input of an input, name both:
  `--override-input doctrine/checks <path>`.
- The hook refuses a gate command with any argument, so an agent
  cannot run the gate this way. Planned: a setting in the git config
  of one checkout, `doctrine.local.<input>`, that the gate reads and
  names in its first line. Without the setting, the gate uses the pin.

### Two repositories in the sandbox

The sandbox binds one checkout for a session and nothing else. A
session in a project cannot see the checkout of a shared repository.
The remote is where the two meet, which is what the pin needs anyway.

- **One session.** The agent clones the shared repository from its
  remote into its home directory in the sandbox. It makes the change
  on a branch there, runs the gate of that repository, and pushes the
  branch. Then it pins the branch in the project and syncs. The clone
  ends with the session, and the pushed branch stays.
- **Two sessions.** One session works in a worktree of the shared
  repository and pushes a branch. The other works in the project and
  pins the branch. The owner carries the name of the branch between
  them.

The project gives the sandbox two things for this: the host of the
remote among the allowed hosts, and a write token for the shared
repository. Without the write token a session prepares the change and
cannot push it.

The `update-doctrine` skill holds both parts: the clone, and the pin
of a pushed branch.

Decided: the sandbox does not learn to bind a second checkout. The
sandbox protects the git files of one checkout, and a second
read-write bind weakens that.

### The shared repositories use each other

Each shared repository can use the other two for its own development,
as this one uses its own doctrine. Each side pins an older commit of
the other, so nix accepts the cycle. Two rules stop the lock files
from growing:

1. The function of each repository takes only `pkgs`. A project then
   needs no other input of that repository.
2. A project points the development inputs of a shared repository at
   its own inputs: `inputs.doctrine.inputs.sandbox.follows = "sandbox"`.

### Similar projects

A search found each part of this approach in use, and no project that
joins them. Only the summaries of the search were read, so check a
project before you depend on it.

| Part | Project | Difference |
|---|---|---|
| Skills through a flake | `flake-skills`, `agent-skills-nix` | Skills only. |
| The setup of an agent through nix | `nix-claude-code` | It configures the machine of a user, not a checkout. |
| Skills and hooks for many projects | The plugins of Claude Code | No checks, no commit lint, no paths for a rule. |
| One source of rules for several agents | `Ruler`, `rulesync` | They write the files of each agent from one source. |
| Synced files with a drift check | `cruft`, `Copier` | They merge a change into an edited file. This sync refuses the file. |
| Shared formatters and checks | `treefmt-nix`, `git-hooks.nix` | A project declares its tools. |

## Steps

Each step is one branch-sized change that leaves the gate green.

1. **Scaffold.** Done. `flake.nix`, `README.md`, nixfmt and
   shellcheck checks. No doctrine text.
2. **Gitlint.** Done. `.gitlint`, `body_rules.py` and the `gitlint`
   app, with a test message for each rule so a rule that stops firing
   fails a check.
3. **Checks.** Done. `instruction-paths` and `claude-md-limit`, each
   with a passing and a failing fixture.
4. **Skills and rules.** Done. Written new, reading the four facts
   from `.claude/project.md`. No project name appears in the text.
5. **`mkDoctrine`.** Done. The sync app, the manifest, the drift
   check, and the three re-exported checks with `root`, `minFiles`
   and the line limit as parameters.
6. **Split the sets.** In part. `core`, `comments`, `shell` and
   `python` exist. `rust`, `nix` and `firmware` do not.
7. **Self-host and example.** Done. This repository syncs from
   itself, and the gate builds `examples/minimal`.
8. **Consume from a first project.** Not started. On a branch there:
   add the input, write `.claude/project.md`, run the sync, delete
   the four old skill copies and the old gitlint files in the same
   commit, keep `.claude/rules/firmware.md` as the project's own, and
   update `CLAUDE.md` to the convention below. Remove the gate of the
   project, or list the hook in `exclude` and keep it.
9. **A local checkout for the gate.** Not started. The gate reads
   `doctrine.local.<input>` from the git config of one checkout. The
   pin stays the default.
10. **The gate as a fact, and the removal check.** Not started.
11. **The `checks` repository.** In part. The formatters and linters
    are done, and this repository uses them. Coverage and CRAP follow
    the plan of that repository.

Do step 8 before the coverage work. The first project that consumes
the doctrine tests the design, and each new feature can break every
project.

Two steps were added to the first plan and are done:

- **The gate.** One runner for every check, with its hook.
- **The rule sets** `comments`, `shell` and `python`, and the older
  scripts brought to them.

## Done means

- In the first consuming project, `/commit`, `/review-branch`,
  `/fix-review` and `/branch-cleanup` run from synced files, and a
  full review, fix and cleanup cycle completes on a real branch.
- `nix run .#gate` there builds `doctrine-drift`, `doctrine-setup`,
  `instruction-paths` and `claude-md-limit` with the checks of the
  project, and lints the branch.
- `sets/` and `lib/` name no project, company or product, and state
  no project fact: no branch name, shell name or crate name. Whatever
  differs between projects comes from `.claude/project.md`.
- Editing a synced skill there by hand fails the drift check.

## What stays in each project

- `CLAUDE.md`: build, flash, targets, verification commands,
  principles. It stops carrying a skills table, a safe-commands list
  and commit doctrine, which duplicate the skills and
  `settings.json`.
- `.claude/project.md`: the four facts.
- `.claude/settings.json`: permissions and hooks. The sync writes the
  file with the entry for the gate hook only when the project has
  none.
- Project-only rules, skills and agents.

## Open

Decisions that wait for the owner:

1. **`gate.devShell`.** It is in the gate and off by default. It was
   added on a misread request. Keep it or remove it.
2. **History.** The branch has commits that replace earlier ones: the
   first gate, then its rebuild, then the scripts brought to the
   rules. Run `/branch-cleanup` before the merge.
3. **The `checks` input.** The flake names the branch `jkr/init` of
   the `checks` repository, because its `main` is empty. Name the
   repository alone after that branch is merged.
4. **The first project.** A small project shows the friction soonest.
5. **The settings entry.** The entry of the hook names the Python
   interpreter by its store path, which changes with `nixpkgs`. The
   setup check then fails and prints the new command. Decide if the
   sync writes the new command itself.

Findings of the first review that are not fixed:

1. The plan-reference rule of gitlint rejects ordinary wording, such
   as "stage 2 bootloader".
2. The sync writes to the top of the git repository. The checks read
   the root of the flake. A flake in a subdirectory fails the drift
   check.
3. `instruction-paths` sees only tracked files. A correct reference
   to an untracked file fails.
4. A synced file loses its executable bit. The settings entry names
   the interpreter of the hook for that reason.

Work from one consuming project that can be adopted. Each item is a
check, and the gate builds a check of a project with no change:

1. A check that the crates of a cargo workspace depend only on lower
   layers.
2. Rules for Rust dependencies: no publish, a licence allow list, a
   reason beside each exception.

These need the `rust` set, and a set that can add checks. The coverage
floor and the CRAP baseline of that project moved to the plan of the
`checks` repository.

## Not in scope

- The bubblewrap sandbox, which has its own repository. The two meet
  in one place: the sandbox binds the agent's user-level skills
  read-only, and project skills arrive through the checkout, so
  nothing here needs installing into the sandbox.
- Subagent definitions.

## Not verified

- The gate on a large build. The count of builds, the line after a
  silence and the output of some hundred small derivations ran only
  against the stand-in and the 13 checks of this repository.
- The gate when a dependency of a check fails. The code marks the
  check as failed and `log` prints the errors of the run. No real
  build has shown it.
- The hook in a live session. It refuses and passes the commands of
  its test. No session has started with the settings in place.
- `gate.devShell` against a real dev shell.
- A change to a shared repository from a session in the sandbox. No
  agent session ran in the sandbox yet.
- Whether a Claude Code plugin can ship path-scoped rules. The plan
  assumes it cannot; if it can, the plugin comparison changes but the
  gitlint and check arguments stand.
- Whether `commit` should be model-invocable, so the model commits on
  its own, in every project.
