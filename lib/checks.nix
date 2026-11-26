# The checks that hold a sandbox to its guarantees. mkSandbox returns
# them, so they run in the consumer's `nix flake check` against the
# source the consumer pinned and the parameters the consumer passed.
{
  pkgs,
  name,
  # The programs of each agent, from lib/default.nix.
  built,
  # The onboarding program, which the launchers run.
  onboarding,
  # True when a session works in every working tree of the repository.
  worktrees,
  claudeCode,
}:
let
  inherit (pkgs) lib;

  scripts = ../scripts;

  # One listener per path out of the namespace, each spelled once: the
  # socket bridge on the host in session.sh, and in sandbox.sh the proxy
  # port and the bridge loop inside the namespace.
  declaredListenerSpellings = 3;

  hardening = pkgs.writeShellApplication {
    name = "${name}-hardening-test";
    runtimeInputs = with pkgs; [
      git
      coreutils
      findutils
    ];
    excludeShellChecks = [ "SC2329" ];
    text =
      builtins.readFile ../scripts/common.sh
      + builtins.readFile ../scripts/gitdirs.sh
      + builtins.readFile ../tests/hardening.sh;
  };
in
{
  # Every program is a shell application, so building it runs shellcheck
  # over its whole text. An app carries a program path and not a
  # package, so the programs reach `checks` as this one derivation.
  agent-programs = pkgs.runCommand "${name}-programs" { } ''
    cat > $out << 'EOF'
    ${onboarding}
    ${lib.concatMapStringsSep "\n" (b: b.launcher) (builtins.attrValues built)}
    EOF
  '';

  # The proxy socket is the only egress. This reads spellings and not
  # sockets, so it holds the source: the namespace is unshared, nothing
  # shares the host network, exactly the declared listeners are spelled,
  # and every line of every allowlist is anchored. socat abbreviates
  # LISTEN to L in any case, so both spellings count, with the hyphen
  # and the colon around them so the tinyproxy Listen directive stays
  # out.
  agent-egress = pkgs.runCommand "${name}-egress" { } ''
    code=$(cat ${scripts}/*.sh | grep -v '^\s*#')
    if ! grep -q -- '--unshare-all' <<< "$code"; then
      echo "ERROR: the sandbox does not unshare the network namespace." >&2
      exit 1
    fi
    if grep -q -- '--share-net' <<< "$code"; then
      echo "ERROR: the sandbox shares the host network; all egress must go through the proxy socket." >&2
      exit 1
    fi
    if ! grep -q 'FilterDefaultDeny Yes' <<< "$code"; then
      echo "ERROR: the proxy filter is not an allowlist." >&2
      exit 1
    fi
    listeners=$({ grep -oiE -e '-l(isten)?:' <<< "$code" || true; } | wc -l)
    echo "listener spellings: $listeners / ${toString declaredListenerSpellings}"
    if [ "$listeners" -ne ${toString declaredListenerSpellings} ]; then
      echo "ERROR: the scripts spell $listeners listeners; exactly ${toString declaredListenerSpellings} are allowed." >&2
      echo "A new listener needs this check changed, with the reason." >&2
      exit 1
    fi
    for filter in ${lib.concatMapStringsSep " " (b: "${b.filter}") (builtins.attrValues built)}; do
      if grep -vqE '^\^.*\$$' "$filter"; then
        echo "ERROR: $filter has a line that is not anchored at both ends:" >&2
        grep -vE '^\^.*\$$' "$filter" >&2
        exit 1
      fi
    done
    touch $out
  '';

  # The namespace flags and the read-only git paths, asserted on the
  # invocation the sandbox program builds for three layouts; see
  # tests/hardening.sh. What only the host side carries is held to the
  # source below, because nothing builds it.
  agent-hardening = pkgs.runCommand "${name}-hardening" { } ''
    ${lib.getExe hardening} ${built.claude.sandbox} ${if worktrees then "1" else "0"} ${
      lib.concatMapStringsSep " " (o: "${o.source}=${o.target}") built.claude.agent.overlays
    }

    fail=0
    # The comments come off into a word first and not through a pipe:
    # under pipefail a grep -q that matches early leaves the stripping
    # grep writing into a closed pipe.
    require() {
      local code
      code=$(grep -v '^\s*#' "${scripts}/$1")
      if ! grep -qF -- "$2" <<< "$code"; then
        echo "ERROR: scripts/$1 is missing $3 ($2)." >&2
        fail=1
      fi
    }
    require session.sh 'daemon --force-untrusted' 'the untrusting proxy in front of the nix daemon'
    require session.sh 'SHELL="$BASH" script -qefc' 'the pty relay between the session and the terminal'
    require session.sh 'which is privileged' 'the warning for a privileged sandbox user'
    require sandbox.sh '--bind "$nixProxy" "$nixDaemonSocket"' 'the proxy bound over the nix daemon socket'
    require sandbox.sh '>("$python" "$rebind" "''${protected[@]}")' 'the watcher that binds a replaced git path again'
    require launcher.sh 'exec sudo -u "$sandboxUser"' 'the switch to the sandbox user'
    require setup.sh 'split_git_acl "$group"' 'the read-only git config for the sandbox group'
    require setup.sh 'chmod +t "$HOME/$agentStateDir"' 'the sticky bit on the shared agent state'
    [ "$fail" -eq 0 ] || exit 1

    touch $out
  '';

  # Claude Code merges a set of settings and policy files from its state
  # directory, which is read-write and shared by every checkout, so the
  # agent definition locks each one read-only. The lock is an allowlist,
  # so a release that adds a settings file would leave it writable and
  # shared until the list names it. This reads the file names out of the
  # binary and fails if one is neither locked nor private, so a new
  # settings file is a red build and not a silent channel into the next
  # session.
  claude-settings =
    let
      placed = built.claude.agent.readOnlyPaths ++ built.claude.agent.privatePaths;
    in
    pkgs.runCommand "${name}-claude-settings" { } ''
      # A quoted JSON file name that carries "settings" or "policy",
      # which is how Claude Code names this class.
      names=$(grep -raohE '"[a-zA-Z0-9._-]*(settings|policy)[a-zA-Z0-9._-]*\.json"' \
        ${claudeCode} | tr -d '"' | sort -u)
      if [ -z "$names" ]; then
        echo "ERROR: no settings file name was found in the Claude Code binary." >&2
        echo "The pattern no longer matches, so this check tests nothing." >&2
        exit 1
      fi
      fail=0
      for n in $names; do
        # A file the binary keeps in a subdirectory is joined from the
        # directory and the bare name, so the directory spelled beside
        # it also counts.
        dirs=$( (grep -raohE "\"[a-zA-Z0-9._-]+\",\"''${n//./\\.}\"" ${claudeCode} || true) \
          | cut -d'"' -f2 | sort -u)
        placed=0
        for p in "$n" $dirs; do
          case " ${lib.concatStringsSep " " placed} " in
            *" $p "*) placed=1 ;;
          esac
        done
        if [ "$placed" -eq 0 ]; then
          echo "ERROR: $n is writable and shared: lib/agents.nix does not place it." >&2
          echo "Add it to claude.readOnlyPaths, or to privatePaths if it is per-session state." >&2
          fail=1
        fi
      done
      [ "$fail" -eq 0 ] || exit 1
      touch $out
    '';
}
