# mkDoctrine: what a project calls from its flake to get the shared
# skills, rules, gitlint files and checks.
#
#   doctrine.lib.mkDoctrine {
#     inherit pkgs;
#     root = ./.;
#     sets = {
#       rust = { };
#       firmware.paths = [ "firmware/**/*.rs" ];
#     };
#   }
#
# `core` is always included. Every other set is included only when the
# project names it. A set's rules apply to the paths the project gives,
# or to the default in the set's `set.nix`; a set marked `requirePaths`
# has no default, since only the project knows where that code lives.
#
# Returns `packages` and `apps` with `sync-doctrine`, `gitlint` and
# `gate`, `checks.doctrine-drift`, `checks.doctrine-setup`,
# `checks.instruction-paths`, `checks.claude-md-limit`, and `files`,
# the tree the sync copies.
#
# The first argument is where the sets are read from. The flake gives
# it, so a project never does.
{ setsDir }:
{
  pkgs,
  # The project's source tree, for the checks.
  root,
  sets ? { },
  # Synced paths the project wants to own. They are left out of the
  # sync, so the project's file of that name is never touched.
  exclude ? [ ],
  # `gate.steps` adds the project's own steps to the gate, a name to a
  # shell command each; see gate.nix. A check that can run in a build
  # belongs in the flake's `checks`, which the gate builds already.
  # `gate.devShell` names the dev shell a run enters first, and
  # `gate.nixArguments` are passed to every nix command of a run.
  gate ? { },
  minFiles ? 1,
  maxLines ? 200,
}:
let
  inherit (pkgs) lib;

  python = lib.getExe pkgs.python3;

  available = lib.attrNames (
    lib.filterAttrs (_: type: type == "directory") (builtins.readDir setsDir)
  );
  requested = {
    core = { };
  }
  // sets;
  unknown = lib.subtractLists available (lib.attrNames requested);

  # A misspelt option would otherwise do nothing and say nothing.
  takesOnly =
    what: known: given:
    let
      strange = lib.subtractLists known (lib.attrNames given);
    in
    lib.assertMsg (strange == [ ])
      "doctrine: ${what} does not take ${lib.concatStringsSep ", " strange}; it takes ${lib.concatStringsSep ", " known}";

  # What a set says of itself in its `set.nix`: the default paths of
  # its rules and the settings entry of each of its hooks.
  declarationOf =
    name:
    let
      file = setsDir + "/${name}/set.nix";
    in
    if builtins.pathExists file then import file else { };

  # The paths a set's rules apply to. An empty list means the rules
  # carry no scope and load everywhere.
  pathsOf =
    name: config:
    let
      declaration = declarationOf name;
    in
    if config ? paths then
      config.paths
    else if declaration.requirePaths or false then
      throw "doctrine: the set '${name}' needs `sets.${name}.paths`, the globs its rules apply to"
    else
      declaration.paths or [ ];

  frontmatter =
    name: paths:
    pkgs.writeText "${name}-frontmatter" ''
      ---
      paths:
      ${lib.concatMapStrings (path: "  - \"${path}\"\n") paths}---

    '';

  renderSet =
    name: config:
    let
      paths = pathsOf name config;
      scope = lib.optionalString (paths != [ ]) (frontmatter name paths);
    in
    "bash ${./render.sh} ${setsDir + "/${name}"} $out ${scope}";

  files =
    if unknown != [ ] then
      throw "doctrine: unknown sets ${lib.concatStringsSep ", " unknown}; available: ${lib.concatStringsSep ", " available}"
    else
      pkgs.runCommand "doctrine-files" { } ''
        mkdir -p $out/.claude
        ${lib.concatStringsSep "\n" (lib.mapAttrsToList renderSet requested)}

        cd $out
        # A path that does not exist is a typo, so `rm` must fail on it.
        ${lib.concatMapStrings (path: "rm -- ${lib.escapeShellArg path}\n") exclude}
        find . -mindepth 1 -type d -empty -delete

        # The manifest: every synced file and its hash.
        find . -type f | sed 's|^\./||' | LC_ALL=C sort | xargs -r -d '\n' sha256sum >"$TMPDIR/lock"
        mkdir -p .claude
        cp "$TMPDIR/lock" .claude/doctrine.lock
      '';

  # The program that runs a hook. The agent starts a hook outside nix,
  # where no Python may be on the path, so a Python hook gets the one
  # of this package set by its store path.
  runnerOf = file: if lib.hasSuffix ".py" file then python else "bash";

  # The hooks the requested sets declare and the project did not take
  # out, each with the event and the matcher it runs on.
  hooksOf =
    name:
    lib.mapAttrsToList (
      file: entry:
      let
        source = setsDir + "/${name}/hooks/${file}";
      in
      if builtins.pathExists source then
        entry
        // {
          path = ".claude/hooks/${file}";
          runner = runnerOf file;
        }
      else
        throw "doctrine: the set '${name}' declares the hook ${file}, which it does not have"
    ) ((declarationOf name).hooks or { });
  hooks = lib.filter (hook: !lib.elem hook.path exclude) (
    lib.concatMap hooksOf (lib.attrNames requested)
  );

  # The settings a project with none of its own starts from: one entry
  # for each synced hook.
  settings = (pkgs.formats.json { }).generate "doctrine-settings.json" {
    hooks = lib.mapAttrs (
      _:
      map (hook: {
        inherit (hook) matcher;
        hooks = [
          {
            type = "command";
            command = "${hook.runner} \"$CLAUDE_PROJECT_DIR/${hook.path}\"";
          }
        ];
      })
    ) (lib.groupBy (hook: hook.event) hooks);
  };

  settingsArgument = lib.optionalString (hooks != [ ]) "--settings ${settings}";

  facts = ../templates/project.md;

  # The paths the project owns, one per line, for the sync.
  ownedList = pkgs.writeText "doctrine-owned" (lib.concatMapStrings (path: "${path}\n") exclude);

  syncApp = pkgs.writeShellApplication {
    name = "sync-doctrine";
    runtimeInputs = [ pkgs.git ];
    text = ''
      exec ${python} ${./sync.py} --pinned ${files} write \
        --facts ${facts} --owned ${ownedList} \
        ${settingsArgument} "$@"
    '';
  };

  gitlintApp = import ./gitlint.nix { inherit pkgs; };

  gateApp = import ./gate.nix (
    {
      inherit pkgs;
      gitlint = gitlintApp;
    }
    // gate
  );

  packages = {
    sync-doctrine = syncApp;
    gitlint = gitlintApp;
    gate = gateApp;
  };

  descriptions = {
    sync-doctrine = "Copy the pinned doctrine files into the checkout";
    gitlint = "Lint the commit messages in <base>..HEAD";
    gate = "Run every check on the commit at HEAD and keep the result";
  };

  # check <name> <command>: a check that passes when the command does.
  check =
    name: command:
    pkgs.runCommand "${name}-check" { } ''
      ${command}
      touch $out
    '';
in
assert takesOnly "`gate`" [
  "steps"
  "devShell"
  "nixArguments"
] gate;
assert lib.all (name: takesOnly "`sets.${name}`" [ "paths" ] requested.${name}) (
  lib.attrNames requested
);
{
  inherit files packages;

  apps = lib.mapAttrs (name: package: {
    type = "app";
    program = lib.getExe package;
    meta.description = descriptions.${name};
  }) packages;

  checks = {
    doctrine-drift = check "doctrine-drift" "${python} ${./sync.py} --pinned ${files} check-drift ${root}";
    doctrine-setup = check "doctrine-setup" "${python} ${./sync.py} --pinned ${files} check-setup --facts ${facts} ${settingsArgument} ${root}";
    instruction-paths = check "instruction-paths" "${python} ${./instruction_paths.py} ${root} ${toString minFiles}";
    claude-md-limit = check "claude-md-limit" "bash ${./claude_md_limit.sh} ${root} ${toString maxLines}";
  };
}
