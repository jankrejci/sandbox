# The program that puts a session in its namespace: what it finds on
# PATH, the files that describe the inside, and the values
# scripts/sandbox.sh builds the bwrap invocation from.
{
  pkgs,
  name,
  # The agent to run, one of the definitions in agents.nix.
  agent,
  proxy,
  ssh,
  # The host-side layout lib/default.nix owns, so the binds here and the
  # directories the launcher makes name the same paths.
  layout,
  gitHost,
  bridges,
  extraPackages,
  sharedCaches,
  # The credentials that answer git, as `name:host`, those that cross as
  # a variable, as `VARIABLE=file`, and the names of those with a write
  # token.
  gitCredentials,
  envCredentials,
  writeCredentials,
  # True binds every working tree of the repository.
  worktrees,
}:
let
  inherit (pkgs) lib;
  inherit (lib) escapeShellArg optionalString;
  words = lib.concatStringsSep " ";

  # What the session finds on PATH before it enters a dev shell: enough
  # to read the tree, run git and start `nix develop`. git-absorb turns
  # a staged fix into fixup commits, which review workflows run without
  # a dev shell. socat serves the listeners on the sandbox loopback and
  # carries ssh through the proxy. python3 rewrites the text sed and awk
  # cannot, and drives the escape probes.
  packages =
    (with pkgs; [
      bash
      coreutils
      curl
      diffutils
      fd
      findutils
      gawk
      git
      git-absorb
      gnugrep
      gnused
      gnutar
      gzip
      jq
      less
      nix
      openssh
      patch
      procps
      python3
      ripgrep
      socat
      which
    ])
    ++ extraPackages;

  # The configuration that has to reach git as a file. nix reads a
  # repository with libgit2, which takes its configuration from the
  # files alone and never from the GIT_CONFIG_* variables, so a setting
  # nix needs crosses here and the rest cross as variables. It sits at
  # the XDG path because the operator's own ~/.gitconfig is bound over
  # the other one, and git reads the two together.
  #
  # safe.directory takes every path, because the checkout stays the
  # operator's while the session runs as the sandbox user, and git
  # refuses a repository another user owns. The namespace is what bounds
  # the session, so a repository it reaches is one the binds allow.
  gitConfig = pkgs.writeText "${name}-gitconfig" ''
    [safe]
      directory = *
  '';

  # The credential helper git runs as `<helper> <host> <file> <operation>`,
  # where `<file>` is the token file without its extension. It answers
  # for its one host from the token and the user name beside it, and it
  # only answers: git's own store helper also writes after a successful
  # login, which fails on a read-only file and prints an error on every
  # fetch. A token with no user name gets one, because a git host reads
  # only the token and refuses a blank name.
  credentialHelper = pkgs.writeShellScript "${name}-git-credential" ''
    [ "$3" = get ] || exit 0
    host=
    while IFS== read -r key value; do
      [ "$key" = host ] && host=$value
    done
    [ "$host" = "$1" ] && [ -r "$2.txt" ] || exit 0
    user=token
    [ -r "$2.user" ] && user=$(cat "$2.user")
    printf 'username=%s\npassword=%s\n' "$user" "$(cat "$2.txt")"
  '';

  # A bridge's host answers on the bridge's loopback address inside, so
  # a client that ignores the proxy variables connects to a listener
  # there, which tunnels through the proxy to the host by name.
  hosts = pkgs.writeText "${name}-hosts" (
    "${proxy.loopback} localhost\n"
    + "${proxy.loopback6} localhost ip6-localhost ip6-loopback\n"
    + lib.concatMapStrings (b: "${b.loopback} ${b.host} ${b.name}\n") bridges
  );
in
# The session program runs this once the host side is up. Its
# arguments are in scripts/sandbox.sh.
lib.getExe (
  pkgs.writeShellApplication {
    name = "${name}-${agent.name}-sandbox";
    runtimeInputs = with pkgs; [
      bubblewrap
      coreutils
      findutils
      git
    ];
    text = ''
      bwrapBin=${pkgs.bubblewrap}/bin/bwrap
      env=${pkgs.coreutils}/bin/env
      bash=${pkgs.bash}/bin/bash
      python=${pkgs.python3}/bin/python3
      rebind=${../scripts/rebind.py}
      hosts=${hosts}
      caBundle=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt
      nixDaemonSocket=/nix/var/nix/daemon-socket/socket
      path=${escapeShellArg "${lib.makeBinPath packages}:${agent.package}/bin"}
      cacheDir=${escapeShellArg layout.cacheDir}
      sharedCaches=${escapeShellArg (words sharedCaches)}
      shareDir=${escapeShellArg layout.shareDir}
      configDir=${escapeShellArg layout.configDir}
      writeConfigDir=${escapeShellArg layout.writeConfigDir}
      bridgeDir=${escapeShellArg layout.bridgeDir}
      stateDir=${escapeShellArg agent.stateDir}
      agentStateDir=${escapeShellArg (layout.agentStateDir agent)}
      agentReadOnlyPaths=${escapeShellArg (words agent.readOnlyPaths)}
      agentPrivatePaths=${escapeShellArg (words agent.privatePaths)}
      agentHostPaths=${escapeShellArg (words agent.hostPaths)}
      promptBindSrc=${escapeShellArg (optionalString (agent ? promptBind) "${agent.promptBind.file}")}
      promptBindTarget=${escapeShellArg (optionalString (agent ? promptBind) agent.promptBind.target)}
      agentOverlays=${escapeShellArg (words (map (o: "${o.source}=${o.target}") (agent.overlays or [ ])))}
      agentRun=${agent.run}
      allWorktrees=${if worktrees then "1" else "0"}
      sshConfigFile=${escapeShellArg (optionalString ssh.enable ssh.configFile)}
      sshKnownHosts=${escapeShellArg ssh.knownHosts}
      gitHost=${escapeShellArg (if gitHost == null then "" else gitHost)}
      gitConfig=${gitConfig}
      gitCredentials=${escapeShellArg (words gitCredentials)}
      envCredentials=${escapeShellArg (words envCredentials)}
      writeCredentials=${escapeShellArg (words writeCredentials)}
      credentialHelper=${credentialHelper}
      proxyUrl=${escapeShellArg "http://${proxy.loopback}:${toString proxy.port}"}
      loopback=${proxy.loopback}
      proxyPort=${toString proxy.port}
      bridgeCount=${toString (builtins.length bridges)}
      bridgeListeners=${
        escapeShellArg (words (map (b: "${b.loopback} ${toString b.port} ${b.host}") bridges))
      }
    ''
    + builtins.readFile ../scripts/common.sh
    + builtins.readFile ../scripts/sandbox.sh;
  }
)
