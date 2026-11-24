# mkSandbox: one agent with its permission prompts off, inside a
# bubblewrap namespace that is the whole protection. An unattended
# session can edit the checkout and build it, and can do nothing else to
# the host.
#
# A parameter can add reach, and it is a line in the consumer's flake,
# so a widening is reviewed there. Nothing a session can write widens
# anything. The threat model is docs/SANDBOX.md.
#
# Returns `{ apps, checks }`: one app per agent in agents.nix, and the
# checks that hold the sandbox to its guarantees.
{
  claudeCode,
  codexCli,
}:
{
  pkgs,
  # The prefix of the host paths (~/.config/<name>, ~/.local/share/<name>,
  # ~/.cache/<name>), of the package names and of the log lines.
  name ? "agent-sandbox",
  # Hostnames a session may reach, beside the core list in proxy.nix and
  # the agent's own.
  allowedHosts ? [ ],
  # Extended regular expressions for hosts with no name, such as a
  # private network. Each is anchored at both ends.
  allowedPatterns ? [ ],
  # CONNECT ports beyond 443. Each opens on every allowed host.
  connectPorts ? [ ],
  # Listeners inside the namespace, for a client that ignores the proxy
  # variables: `{ name, host, port, loopback }`. The host's name
  # resolves to `loopback` inside, where a listener on `port` tunnels to
  # the host through the proxy.
  bridges ? [ ],
  # Hosts the session may ssh to with the sandbox's own key:
  # `{ name, host, user ? "agent", port ? 22 }`.
  sshHosts ? [ ],
  # Secrets the operator keeps for the session. Each is one token in a
  # file of its own under the config dir, which the onboarding asks for
  # and the session only reads. What a token is used for is declared
  # per credential, and any combination is valid:
  #
  #   name      required; the file is credentials/<name>.txt
  #   host      the service's hostname, added to the allowlist
  #   git       true: git answers on `host` with this token
  #   env       a variable that carries the token inside the session,
  #             for a client that reads one, such as GH_TOKEN
  #   user      the user name that goes with the token, when it is fixed
  #   askUser   true: the onboarding asks for the user name, such as the
  #             email of an account, and keeps it in credentials/<name>.user
  #   userEnv   a variable that carries the user name inside the session
  #   write     true: a second token with more rights, kept apart and
  #             bound only on a `--write` launch, where it replaces the
  #             first for git and for `env`
  #   prompt    what the onboarding calls the token when it asks
  #   help      one line shown before the question: where to make the
  #             token and which rights to give it
  #
  # With none of `git` and `env`, the token is a file the session reads.
  credentials ? [ ],
  # The git host whose ssh URLs are rewritten to https, because the
  # session holds a token and no key for it.
  gitHost ? null,
  # Packages on the session's PATH beside the base list in sandbox.nix.
  extraPackages ? [ ],
  # A file appended to the base prompt of each agent.
  promptExtra ? null,
  # Home-relative paths every checkout shares, a directory when it ends
  # in a slash. The default is cargo's download caches and their lock
  # files: a registry download is the same bytes whichever checkout
  # asks. The rest of the home is private, so a cargo config one session
  # writes cannot run in another checkout's build.
  sharedCaches ? [
    ".cargo/registry/"
    ".cargo/git/"
    ".cargo/.package-cache"
    ".cargo/.package-cache-mutate"
  ],
  # The size of each writable tmpfs, and the ceiling the overlay may
  # lower. bwrap leaves them at half of RAM each.
  limits ? { },
  # The user the onboarding offers when the overlay names none.
  defaultUser ? "agent",
  # What every Claude Code session gets from the consumer's flake:
  #
  #   skills    a directory bound read-only over the agent's `skills`
  #   rules     a directory bound read-only over the agent's `rules`
  #   settings  settings merged into those the launcher passes, such as
  #             the entries of hooks
  claude ? { },
}:
let
  inherit (pkgs) lib;
  inherit (lib) escapeShellArg;
  words = lib.concatStringsSep " ";

  sizes = {
    tmpfsSizeMiB = 8192;
    shmSizeMiB = 2048;
  }
  // limits;

  normalCredentials = map (
    c:
    {
      host = null;
      git = false;
      env = null;
      user = null;
      askUser = false;
      userEnv = null;
      write = false;
      prompt = "the ${c.name} token";
      help = null;
    }
    // c
  ) credentials;
  normalSshHosts = map (
    h:
    {
      user = "agent";
      port = 22;
    }
    // h
  ) sshHosts;

  # The parameters are checked here, at evaluation, so a mistake is an
  # error in the consumer's flake and not a session that starts wider or
  # narrower than was meant.
  isName = s: builtins.isString s && builtins.match "[a-z][a-z0-9-]*" s != null;
  isHost = s: builtins.isString s && builtins.match "[A-Za-z0-9.-]+" s != null;
  isRelative =
    s: builtins.isString s && builtins.match "[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*/?" s != null;
  unique = xs: lib.unique xs == xs;
  isOneLine = s: builtins.isString s && builtins.match "[^\t\n]+" s != null;
  # A variable a credential may set. The sandbox sets its own variables
  # for the proxy, git, nix and the loader, and a credential must not
  # replace one of them.
  isFreeVariable =
    s:
    builtins.isString s
    && builtins.match "[A-Z][A-Z0-9_]*" s != null
    &&
      builtins.match "(GIT_CONFIG|NIX|LD)_.*|.*_PROXY|PATH|HOME|USER|TERM|LANG|SSL_CERT_FILE" s == null;
  credentialVariables = lib.concatMap (
    c: lib.optional (c.env != null) c.env ++ lib.optional (c.userEnv != null) c.userEnv
  ) normalCredentials;
  credentialFields = [
    "name"
    "host"
    "git"
    "env"
    "user"
    "askUser"
    "userEnv"
    "write"
    "prompt"
    "help"
  ];
  problems = lib.concatLists [
    (lib.optional (!isName name) "name must match [a-z][a-z0-9-]*")
    (map (f: "claude: unknown field ${f}") (
      lib.subtractLists [
        "skills"
        "rules"
        "settings"
      ] (builtins.attrNames claude)
    ))
    (lib.optional (
      builtins.match "[a-z_][a-z0-9_-]*" defaultUser == null
    ) "defaultUser must be a user name")
    (lib.optional (!builtins.all isHost allowedHosts) "allowedHosts must be hostnames")
    (lib.optional (!builtins.all builtins.isString allowedPatterns) "allowedPatterns must be strings")
    (lib.optional (!builtins.all builtins.isInt connectPorts) "connectPorts must be numbers")
    (lib.optional (gitHost != null && !isHost gitHost) "gitHost must be a hostname")
    (lib.optional (
      !builtins.all (p: isRelative p && !lib.hasInfix ".." p) sharedCaches
    ) "sharedCaches must be paths under the home, without `..`")
    (lib.optional (
      builtins.attrNames sizes != [
        "shmSizeMiB"
        "tmpfsSizeMiB"
      ]
    ) "limits takes tmpfsSizeMiB and shmSizeMiB only")
    (lib.optional (!unique (map (c: c.name) normalCredentials)) "credential names must be unique")
    (lib.optional (!unique credentialVariables) "two credentials set the same variable")
    (lib.concatMap (
      c:
      lib.concatLists [
        (lib.optional (!isName c.name) "credential name ${toString c.name} must match [a-z][a-z0-9-]*")
        (map (f: "credential ${c.name}: unknown field ${f}") (
          lib.subtractLists credentialFields (builtins.attrNames c)
        ))
        (lib.optional (c.host != null && !isHost c.host) "credential ${c.name}: host must be a hostname")
        (lib.optional (c.git && c.host == null) "credential ${c.name}: git = true needs a host")
        (lib.optional (
          c.env != null && !isFreeVariable c.env
        ) "credential ${c.name}: env must be an upper-case variable the sandbox does not set itself")
        (lib.optional (
          c.userEnv != null && !isFreeVariable c.userEnv
        ) "credential ${c.name}: userEnv must be an upper-case variable the sandbox does not set itself")
        (lib.optional (
          c.userEnv != null && c.user == null && !c.askUser
        ) "credential ${c.name}: userEnv needs user or askUser")
        (lib.optional (c.user != null && c.askUser) "credential ${c.name}: set user or askUser, not both")
        (lib.optional (
          c.user != null && builtins.match "[^\t\n ]+" c.user == null
        ) "credential ${c.name}: user must be one word")
        (lib.optional (!isOneLine c.prompt) "credential ${c.name}: prompt must be one line without a tab")
        (lib.optional (
          c.help != null && !isOneLine c.help
        ) "credential ${c.name}: help must be one line without a tab")
      ]
    ) normalCredentials)
    (lib.concatMap (
      b:
      lib.optional (
        !(
          isName (b.name or null)
          && isHost (b.host or null)
          && builtins.isInt (b.port or null)
          && builtins.match "127\\.[0-9]+\\.[0-9]+\\.[0-9]+" (b.loopback or "") != null
        )
      ) "bridge ${b.name or "?"}: needs a name, a host, a port and a 127.x.y.z loopback"
    ) bridges)
    (lib.concatMap (
      h:
      lib.optional (
        !(isName (h.name or null) && isHost (h.host or null) && builtins.isInt h.port && isName h.user)
      ) "sshHost ${h.name or "?"}: needs a name and a host"
    ) normalSshHosts)
  ];
  checked =
    if problems == [ ] then true else throw "mkSandbox ${name}: ${lib.concatStringsSep "; " problems}";

  # The host-side layout, all under the operator's home.
  layout = rec {
    # The operator's secrets and the overlay, bound read-only, so the
    # session can use a token and cannot change or add one.
    configDir = ".config/${name}";
    # The tokens with more rights. A directory of their own, because the
    # one above is bound into every session and this one only into a
    # session started with --write.
    writeConfigDir = ".config/${name}-write";
    # The private homes, one per checkout, and the agents' state. Data
    # and not cache, because the memory a session writes is not
    # disposable.
    dataDir = ".local/share/${name}";
    # The state directory of an agent, shared by every checkout. It
    # carries the agent's own login and settings, so the operator's own
    # login never reaches the user the sandbox runs as.
    agentStateDir = agent: "${dataDir}/state/${agent.name}";
    cacheDir = ".cache/${name}";
    # Where the operator leaves a file for the session; the same `~/`
    # path on both sides.
    shareDir = "${cacheDir}/share";
    # The bridge directories, one per session, holding the proxy socket.
    # Outside the cache, because the cache is bound into every sandbox
    # and a session could then unlink another's socket. The path inside
    # is short and fixed, because a unix socket address is capped at 108
    # bytes.
    bridgeRootDir = ".cache/${name}-bridges";
    bridgeDir = "/run/bridge";
    overlayFile = "${configDir}/sandbox.toml";
  };

  # The uid the kernel shows for every owner the user namespace cannot
  # map, which is what a store path belongs to inside.
  overflowId = 65534;

  # How long the onboarding waits for the upstream before it reports
  # from the last fetch, so a start offline is not held up.
  fetchTimeoutSeconds = 10;

  proxy = import ./proxy.nix { inherit pkgs name; };
  ssh = import ./ssh.nix {
    inherit pkgs name proxy;
    inherit (layout) configDir dataDir;
    sshHosts = normalSshHosts;
  };

  # The base prompt of an agent with the consumer's addition after it.
  mkPrompt =
    base:
    if promptExtra == null then
      base
    else
      pkgs.concatText "${name}-prompt.txt" [
        base
        promptExtra
      ];
  agents = import ./agents.nix {
    inherit
      pkgs
      name
      claudeCode
      codexCli
      ;
    inherit (layout) configDir;
    claudeFiles = {
      skills = null;
      rules = null;
      settings = { };
    }
    // claude;
    prompts = {
      claude = mkPrompt ../prompts/claude.txt;
      codex = mkPrompt ../prompts/codex.txt;
    };
  };

  # What the sandbox program does with each credential: `name:host` for
  # one that answers git, and `VARIABLE=file` for one that crosses as a
  # variable, the file being the token or the user name beside it.
  gitCredentials = map (c: "${c.name}:${c.host}") (builtins.filter (c: c.git) normalCredentials);
  envCredentials = lib.concatMap (
    c:
    lib.optional (c.env != null) "${c.env}=${c.name}.txt"
    ++ lib.optional (c.userEnv != null) "${c.userEnv}=${c.name}.user"
  ) normalCredentials;
  writeCredentials = map (c: c.name) (builtins.filter (c: c.write) normalCredentials);

  # One line per credential for the banner: its name and its uses.
  credentialSummary = map (
    c:
    c.name
    + lib.optionalString (c.git || c.env != null) (
      "("
      + lib.concatStringsSep "," (lib.optional c.git "git" ++ lib.optional (c.env != null) c.env)
      + ")"
    )
  ) normalCredentials;

  # The credentials as the onboarding reads them: one line each, the
  # fields separated by tabs, `-` for an absent one.
  credentialTable = pkgs.writeText "${name}-credentials" (
    lib.concatMapStrings (
      c:
      lib.concatStringsSep "\t" [
        c.name
        (if c.user != null then c.user else "-")
        (if c.askUser then "1" else "0")
        (if c.write then "1" else "0")
        c.prompt
        (if c.help == null then "-" else c.help)
      ]
      + "\n"
    ) normalCredentials
  );

  # Every program is a shell application, so building it runs shellcheck
  # over the whole text, which is the gate the script fragments get.
  # common.sh is shared, so a program that does not call one of its
  # functions is not at fault.
  mkProgram =
    program: runtimeInputs: text:
    lib.getExe (
      pkgs.writeShellApplication {
        name = "${name}-${program}";
        inherit runtimeInputs text;
        excludeShellChecks = [ "SC2329" ];
      }
    );

  # The questions and the report of the onboarding, which setup.sh calls.
  onboard =
    mkProgram "onboard"
      (with pkgs; [
        git
        coreutils
        findutils
        gawk
        gnugrep
        gnused
        openssh
        python3
      ])
      (
        ''
          name=${escapeShellArg name}
          overlayFile=${escapeShellArg layout.overlayFile}
          overlayReader=${../scripts/read-overlay.py}
          tmpMaxMb=${toString sizes.tmpfsSizeMiB}
          shmMaxMb=${toString sizes.shmSizeMiB}
          defaultUser=${escapeShellArg defaultUser}
          configDir=${escapeShellArg layout.configDir}
          writeConfigDir=${escapeShellArg layout.writeConfigDir}
          credentials=${credentialTable}
          sshKeyDir=${escapeShellArg (lib.optionalString ssh.enable ssh.keyDir)}
          fetchTimeoutSeconds=${toString fetchTimeoutSeconds}
        ''
        + builtins.readFile ../scripts/common.sh
        + builtins.readFile ../scripts/onboard.sh
      );

  # One line per agent for the onboarding: the state directory, the
  # login program and the read-only paths, separated by tabs.
  agentTable = pkgs.writeText "${name}-agents" (
    lib.concatMapStrings (
      agent:
      lib.concatStringsSep "\t" [
        (layout.agentStateDir agent)
        (agent.login or "-")
        (words agent.readOnlyPaths)
      ]
      + "\n"
    ) (builtins.attrValues agents)
  );

  # The onboarding: every change to the host that a session needs, as a
  # program of its own. The launcher of an agent runs it first, and the
  # operator can run it alone.
  onboarding =
    mkProgram "onboarding"
      (with pkgs; [
        git
        acl
        coreutils
        findutils
        gnugrep
        python3
        util-linux
      ])
      (
        ''
          name=${escapeShellArg name}
          defaultUser=${escapeShellArg defaultUser}
          configDir=${escapeShellArg layout.configDir}
          writeConfigDir=${escapeShellArg layout.writeConfigDir}
          dataDir=${escapeShellArg layout.dataDir}
          cacheDir=${escapeShellArg layout.cacheDir}
          bridgeRootDir=${escapeShellArg layout.bridgeRootDir}
          overlayFile=${escapeShellArg layout.overlayFile}
          overlayReader=${../scripts/read-overlay.py}
          tmpMaxMb=${toString sizes.tmpfsSizeMiB}
          shmMaxMb=${toString sizes.shmSizeMiB}
          writeCredentials=${escapeShellArg (words writeCredentials)}
          agentTable=${agentTable}
          onboard=${onboard}
        ''
        + builtins.readFile ../scripts/common.sh
        + builtins.readFile ../scripts/gitdirs.sh
        + builtins.readFile ../scripts/grants.sh
        + builtins.readFile ../scripts/cleanup.sh
        + builtins.readFile ../scripts/setup.sh
      );

  # The three programs of one agent: the launcher the app runs, the
  # session program it hands over to, and the sandbox program that execs
  # bwrap.
  mkAgent =
    agent:
    let
      # What this agent's sessions may reach: the core, the agent's own
      # hosts, the consumer's, and each bridge and ssh host by name.
      filter = proxy.mkFilter agent.name (lib.unique (
        proxy.coreHosts
        ++ agent.hosts
        ++ allowedHosts
        ++ lib.concatMap (c: lib.optional (c.host != null) c.host) normalCredentials
        ++ map (b: b.host) bridges
        ++ map (h: h.host) normalSshHosts
      )) allowedPatterns;
      ports = lib.unique (
        [ proxy.tlsPort ]
        ++ lib.optional ssh.enable proxy.sshPort
        ++ map (h: h.port) normalSshHosts
        ++ map (b: b.port) bridges
        ++ connectPorts
      );

      sandbox = import ./sandbox.nix {
        inherit
          pkgs
          name
          agent
          proxy
          ssh
          layout
          gitHost
          bridges
          extraPackages
          sharedCaches
          gitCredentials
          envCredentials
          writeCredentials
          ;
      };

      session =
        mkProgram "${agent.name}-session"
          (with pkgs; [
            git
            coreutils
            findutils
            gawk
            gnugrep
            util-linux
            tinyproxy
            socat
            python3
            # The untrusting proxy in front of the nix daemon runs from
            # a nix of the sandbox's own, and does not trust the one on
            # the operator's PATH to honour --force-untrusted.
            nix
          ])
          (
            ''
              name=${escapeShellArg name}
              agentName=${escapeShellArg agent.name}
              credentialSummary=${escapeShellArg (words credentialSummary)}
              configDir=${escapeShellArg layout.configDir}
              writeConfigDir=${escapeShellArg layout.writeConfigDir}
              dataDir=${escapeShellArg layout.dataDir}
              cacheDir=${escapeShellArg layout.cacheDir}
              shareDir=${escapeShellArg layout.shareDir}
              bridgeRootDir=${escapeShellArg layout.bridgeRootDir}
              overlayFile=${escapeShellArg layout.overlayFile}
              overlayReader=${../scripts/read-overlay.py}
              tmpMaxMb=${toString sizes.tmpfsSizeMiB}
              shmMaxMb=${toString sizes.shmSizeMiB}
              writeCredentials=${escapeShellArg (words writeCredentials)}
              sharedCaches=${escapeShellArg (words sharedCaches)}
              stateDir=${escapeShellArg agent.stateDir}
              agentStateDir=${escapeShellArg (layout.agentStateDir agent)}
              agentReadOnlyPaths=${escapeShellArg (words agent.readOnlyPaths)}
              agentPrivatePaths=${escapeShellArg (words agent.privatePaths)}
              sshConfigTemplate=${lib.optionalString ssh.enable "${ssh.configTemplate}"}
              sshKeyDir=${escapeShellArg ssh.keyDir}
              sshConfigFile=${escapeShellArg ssh.configFile}
              sshKnownHosts=${escapeShellArg ssh.knownHosts}
              sshHostNames=${escapeShellArg (words ssh.hostNames)}
              overflowId=${toString overflowId}
              loopback=${proxy.loopback}
              hostPortBase=${toString proxy.hostPortBase}
              hostPortCount=${toString proxy.hostPortCount}
              proxyIdleTimeoutSeconds=${toString proxy.idleTimeoutSeconds}
              startTimeoutSeconds=${toString proxy.startTimeoutSeconds}
              proxyFilter=${filter}
              connectPorts=${escapeShellArg (words (map toString ports))}
              sandbox=${sandbox}
            ''
            + builtins.readFile ../scripts/common.sh
            + builtins.readFile ../scripts/flags.sh
            + builtins.readFile ../scripts/session.sh
          );

      launcher =
        mkProgram agent.name
          (with pkgs; [
            git
            coreutils
            python3
          ])
          (
            ''
              name=${escapeShellArg name}
              overlayFile=${escapeShellArg layout.overlayFile}
              overlayReader=${../scripts/read-overlay.py}
              tmpMaxMb=${toString sizes.tmpfsSizeMiB}
              shmMaxMb=${toString sizes.shmSizeMiB}
              writeCredentials=${escapeShellArg (words writeCredentials)}
              runOnboarding=${if agent.onboarding or true then "1" else "0"}
              onboarding=${onboarding}
              session=${session}
            ''
            + builtins.readFile ../scripts/common.sh
            + builtins.readFile ../scripts/flags.sh
            + builtins.readFile ../scripts/launcher.sh
          );
    in
    {
      inherit
        agent
        launcher
        session
        sandbox
        filter
        ports
        ;
    };

  built = lib.mapAttrs (_: mkAgent) agents;

  mkApp = description: b: {
    type = "app";
    meta.description = description;
    program = b.launcher;
  };
in
assert checked;
{
  apps = {
    claude = mkApp "Claude Code in the ${name} sandbox, with permission prompts off" built.claude;
    codex = mkApp "Codex in the ${name} sandbox, with approvals off" built.codex;
    escape-test = mkApp "The escape battery, run inside the ${name} sandbox" built.escape;
    onboarding = {
      type = "app";
      meta.description = "Make this host and this checkout ready for a ${name} session";
      program = onboarding;
    };
  };

  checks = import ./checks.nix {
    inherit
      pkgs
      name
      built
      onboarding
      claudeCode
      ;
  };
}
