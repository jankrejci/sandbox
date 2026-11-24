# skills

One copy of the agent doctrine every project shares: the workflow
skills, the path-scoped rules, the gitlint rules and a few checks. A
project imports this flake and syncs the files into its own `.claude/`.

## Use in a project

Add the flake as an input and call `mkDoctrine`:

```nix
inputs.doctrine.url = "github:jankrejci/skills";

# in the per-system outputs
doctrine = inputs.doctrine.lib.mkDoctrine {
  inherit pkgs;
  root = ./.;
  sets = {
    rust = { };
    firmware.paths = [ "firmware/**/*.rs" ];
  };
};

apps = doctrine.apps;      # sync-doctrine, gitlint, gate
checks = doctrine.checks;  # doctrine-drift, doctrine-setup, instruction-paths, claude-md-limit
```

Then run `nix run .#sync-doctrine` and commit what it writes.

- `core` is always synced. Name any other set under `sets`.
- `paths` are the globs a set's rules apply to. A set with a default
  scope takes `{ }`.
- `exclude` lists synced paths the project wants to own. The sync
  leaves them alone.
- `.claude/project.md` holds the facts that differ between projects.
  The sync writes a template when the file is missing.
- `nix run .#gate` builds every check of the project's flake and
  lints the commit messages, in one run. A project adds
  its own checks to the flake, or its own steps with `gate.steps`.
- `.claude/doctrine.lock` lists every synced file. A synced file
  edited by hand stops the sync and fails `doctrine-drift`.

## Documentation

- `docs/usage.md`: everything a consuming project needs, with the
  arguments, the outputs and what to do when the sync stops.
- `docs/authoring.md`: how to change a skill, add a rule or a set,
  and what each test covers.
- `examples/minimal/`: the smallest flake that consumes the doctrine.

This repository uses its own doctrine. Its `.claude/skills/`,
`.gitlint` and `.gitlint-rules/` are synced copies of `sets/core/`,
and its flake runs the same checks a project gets.

Not everything is here yet. The rules and the further sets are still
to come; the plan is in `docs/plan/shared-doctrine.md`.

## Checks

```
nix run .#gate      # every check and the commit lint, in one run
nix fmt             # run the formatters and linters
```

## Licence

Everything here is written from scratch for this repository. Nothing
is copied from another project, and no file carries a foreign
copyright header.

No licence file has been chosen yet, so until one is added the default
applies: all rights reserved.
