# The agents the sandbox runs, each as data. There is one sandbox, and
# the agents differ only here: the scripts read these fields and name no
# agent themselves.
#
# The shape of an agent:
#
#   name           the app name
#   package        the package whose bin/ the session finds on PATH
#   hosts          the hostnames this agent needs, added to the allowlist
#                  of its own sessions only
#   stateDir       the $HOME-relative directory the agent reads, bound
#                  whole and read-write from the agent's own state
#                  directory on the host, because it carries the login
#                  and the agent replaces its credential file by a
#                  rename, which a single-file bind cannot survive
#   readOnlyPaths  what every checkout's next session reads, bound back
#                  read-only over the state directory, so one session
#                  cannot run in another through a setting, a plugin or
#                  a skill
#   privatePaths   session state, bound back read-write from the private
#                  home, so it stays with the checkout
#   hostPaths      paths also bound read-only at their host path, for
#                  state the agent records by that absolute path
#   promptBind     for an agent with no system-prompt flag: the prompt
#                  file and the stateDir-relative name it is bound over
#   overlays       optional: store paths bound read-only over a name in
#                  stateDir, as `{ source, target }`, for what the
#                  consumer's flake gives every session
#   login          optional: a program the onboarding runs as the
#                  operator to make a login the session only reads
#   onboarding     optional: false for an agent whose start must leave
#                  the host as it is, so its launcher only checks that
#                  the onboarding ran
#   run            the program the sandbox execs once the listeners are
#                  up; it receives the launcher's extra arguments
{
  pkgs,
  # The prefix of every package name.
  name,
  # The config dir under the home, bound read-only into every session.
  configDir,
  claudeCode,
  codexCli,
  # The prompt of each agent, the base text with the consumer's addition.
  prompts,
  # The skills, the rules and the settings the consumer's flake gives
  # Claude Code, as the `claude` parameter in default.nix describes.
  claudeFiles,
}:
let
  inherit (pkgs) lib;

  # The status line claude draws under the prompt: model, effort, how
  # full the context window is and how much of the five-hour limit is
  # spent, because an unattended session has nobody typing /context.
  statusBarCells = 10;
  statusLine = pkgs.writeShellScript "${name}-statusline" ''
    ${pkgs.jq}/bin/jq -r --argjson cells ${toString statusBarCells} '
      (.context_window.used_percentage // 0) as $pct
      | (($pct * $cells / 100) | floor) as $filled
      | "\(.model.display_name // "-") \(.effort.level // "-") "
        + ("▮" * $filled) + ("▯" * ($cells - $filled))
        + " \($pct)% ctx"
        + " 5h \(.rate_limits.five_hour.used_percentage // "-")%"
    '
  '';

  # The long-lived Claude token, one file the operator owns in the
  # config directory, which the session only reads.
  claudeTokenFile = "${configDir}/claude-token.txt";

  # A setup token lasts a year, so the login makes a new one before
  # then.
  claudeTokenRenewDays = 350;

  # Passed as --settings, which overrides these keys for the session and
  # leaves the files alone.
  #
  # The consumer's settings are the base of the merge, so they cannot
  # replace a key the sandbox sets.
  claudeSettings = builtins.toJSON (
    lib.recursiveUpdate claudeFiles.settings {
      statusLine = {
        type = "command";
        command = "${statusLine}";
      };
      # The answer to the bypass-permissions dialog. Claude Code saves it
      # to the user settings, which the sandbox binds read-only, so
      # without it here the dialog comes back on every launch.
      skipDangerousModePermissionPrompt = true;
    }
  );
in
{
  claude = {
    name = "claude";
    package = claudeCode;
    hosts = [
      "api.anthropic.com"
      "claude.ai"
      "console.anthropic.com"
      "platform.claude.com"
      "code.claude.com"
      "www.anthropic.com"
    ];
    stateDir = ".claude";
    readOnlyPaths = [
      "settings.json"
      "CLAUDE.md"
      "keybindings.json"
      "plugins"
      "skills"
      "rules"
      "agents"
      "commands"
      "hooks"
      "output-styles"
      # The settings and policy files Claude Code merges into its
      # configuration. The state directory is read-write and shared, so
      # a session that wrote one would feed a setting or a permission
      # policy into every checkout's next session. The launcher seeds
      # each absent one as `{}`, so a file this release has not written
      # yet is locked and not left for a session to create. The
      # claude-settings check holds this list to what the binary names.
      "managed-settings.json"
      "policy-limits.json"
      "remote-settings.json"
      "remote-settings-consent.json"
      "launcher-settings.json"
      "cowork_settings.json"
      "settings.local.json"
    ];
    # A state directory a later release adds lands in the shared state
    # until it is named here.
    privatePaths = [
      "projects"
      "sessions"
      "session-env"
      "shell-snapshots"
      "file-history"
      "backups"
      "todos"
      # Instruction-bearing state: a plan, a prompt history line or a
      # job written in one checkout must not reach another's session.
      "plans"
      "history.jsonl"
      "daemon"
      "jobs"
      # The staged settings changes and the consent stores.
      "state"
    ];
    # The plugin registry records each install by its absolute path.
    hostPaths = [ "plugins" ];
    overlays =
      lib.optional (claudeFiles.skills != null) {
        source = claudeFiles.skills;
        target = "skills";
      }
      ++ lib.optional (claudeFiles.rules != null) {
        source = claudeFiles.rules;
        target = "rules";
      };
    login = lib.getExe (
      pkgs.writeShellApplication {
        name = "${name}-claude-login";
        runtimeInputs = with pkgs; [
          coreutils
          gawk
          gnused
          util-linux
        ];
        text = ''
          tokenFile=${lib.escapeShellArg claudeTokenFile}
          renewDays=${toString claudeTokenRenewDays}
          claudeBin=${claudeCode}/bin/claude
        ''
        + builtins.readFile ../scripts/claude-login.sh;
      }
    );
    # The token is read here and not passed in, which keeps it off every
    # command line. It stands in for the login in .credentials.json,
    # which Claude Code writes 0600 and owned by the uid that refreshes
    # it, so the group cannot share it. With no token, the /login flow
    # and its credential file stand.
    run = pkgs.writeShellScript "${name}-claude-run" ''
      export DISABLE_AUTOUPDATER=1
      export DISABLE_ERROR_REPORTING=1
      export DISABLE_TELEMETRY=1
      tokenFile="$HOME/${claudeTokenFile}"
      [ -r "$tokenFile" ] && export CLAUDE_CODE_OAUTH_TOKEN="$(cat "$tokenFile")"
      exec claude \
        --dangerously-skip-permissions \
        --append-system-prompt "$(cat ${prompts.claude})" \
        --settings ${lib.escapeShellArg claudeSettings} \
        "$@"
    '';
  };

  codex = {
    name = "codex";
    package = codexCli;
    hosts = [
      "api.openai.com"
      "auth.openai.com"
      "chatgpt.com"
    ];
    stateDir = ".codex";
    # config.toml names the MCP servers and the hooks every session
    # runs, prompts holds the custom prompts, and instructions.md is the
    # legacy global prompt a session still reads.
    readOnlyPaths = [
      "config.toml"
      "prompts"
      "instructions.md"
    ];
    privatePaths = [
      "sessions"
      "history.jsonl"
      "log"
    ];
    hostPaths = [ ];
    # Codex has no system-prompt flag, so the sandbox facts enter as the
    # global AGENTS.md it reads from its state directory.
    promptBind = {
      file = prompts.codex;
      target = "AGENTS.md";
    };
    # Codex's own landlock sandbox cannot start inside the namespace,
    # and the namespace is the protection here, so the one flag turns
    # off the approvals and that sandbox together.
    run = pkgs.writeShellScript "${name}-codex-run" ''
      exec codex --dangerously-bypass-approvals-and-sandbox "$@"
    '';
  };

  # The escape battery as an agent, so it runs through the same launcher
  # and the same namespace the real agents do. It carries no login, no
  # state and no host of its own; the probes use the tools the sandbox
  # already carries.
  escape = {
    name = "escape-test";
    package = pkgs.coreutils;
    hosts = [ ];
    stateDir = ".escape";
    # A test must not change what it tests, so the battery never makes
    # the host ready and stops when the host is not.
    onboarding = false;
    readOnlyPaths = [ ];
    privatePaths = [ ];
    hostPaths = [ ];
    run = lib.getExe (
      pkgs.writeShellApplication {
        name = "${name}-escape-probes";
        text = builtins.readFile ../scripts/escape-probes.sh;
      }
    );
  };
}
