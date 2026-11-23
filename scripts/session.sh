# The host side of one session. It runs as the user the sandbox runs
# as, after the operator stage, and owns everything a session needs
# around the namespace: the private home, the locks, the allowlist
# proxy behind its socket, the untrusting nix daemon proxy, and the log
# that accounts for what the session sent.
#
# lib/default.nix prepends the values this reads, then common.sh.

# The sandbox user reaches the config directory through its group, so it
# needs the traverse bit on each directory above it and the read bit on
# the directory itself. A chmod on the home takes the traverse away and
# the directory then looks missing, so the directory that blocks the
# path is named.
if [ ! -O "$HOME" ]; then
  dir=$HOME
  for part in ${configDir//\// } ""; do
    if [ ! -x "$dir" ] || { [ -z "$part" ] && [ ! -r "$dir" ]; }; then
      die "the user $(id -un) cannot read $dir. Start the sandbox again as the owner of $HOME, which repairs the access."
    fi
    dir="$dir/$part"
  done
fi

# A privileged account defeats the point of a sandbox user, because an
# escape reaches the host with its rights. The session runs anyway, so a
# workstation that has not made the user yet still works.
if [ "$(id -u)" -eq 0 ] || id -nG | grep -qwE 'wheel|sudo'; then
  printf '\033[1;31mWARNING: the sandbox runs as %s, which is privileged (root, wheel or sudo).\033[0m\n' "$(id -un)" >&2
  printf '\033[1;31mAn escape would reach the host with its rights. Name an unprivileged user in ~/%s.\033[0m\n' "$overlayFile" >&2
fi

parse_flags "$@"
shift "$flagCount"

# The overlay is read here and not taken from the operator stage, so
# nothing in the environment can set a limit past the reader.
overlay=$(python3 "$overlayReader" "$HOME/$overlayFile" "$tmpMaxMb" "$shmMaxMb")
tmpfsSize=$((tmpMaxMb * 1024 * 1024))
shmSize=$((shmMaxMb * 1024 * 1024))
while IFS='=' read -r key value; do
  case "$key" in
    tmpfs_size) tmpfsSize=$value ;;
    shm_size) shmSize=$value ;;
  esac
done <<< "$overlay"

# A write launch stops when a write token is missing, because the
# session would start with no credential for the host it writes to.
if [ "$write" -eq 1 ]; then
  [ -n "$writeCredentials" ] \
    || die "--write needs a credential with write = true, and this sandbox declares none."
  for c in $writeCredentials; do
[ -r "$HOME/$writeConfigDir/credentials/$c.txt" ] \
      || die "--write needs the write token of $c in ~/$writeConfigDir/credentials/$c.txt, and $(id -un) cannot read it. Start again on a terminal and the onboarding asks for it."
  done
fi

# The nix daemon decides on the host whether the user who connects is
# trusted. A trusted user can turn the build sandbox off and set a build
# hook that the daemon runs as root, outside the namespace. So the
# session never reaches the daemon: it reaches a proxy started below
# that treats every client as untrusted. This asks the store which
# daemon that proxy forwards to. An answer that cannot be read refuses
# the launch, before any session state is made. A single-user store has
# no daemon, so there is nothing to forward to and no hook to run.
upstreamStore=$(nix --extra-experimental-features nix-command store info --json 2> /dev/null \
  | python3 -c 'import json, os, sys
try:
    url = json.load(sys.stdin)["url"]
    if url == "daemon":
        path = os.environ.get("NIX_DAEMON_SOCKET_PATH", "/nix/var/nix/daemon-socket/socket")
        print("unix://" + path)
    elif url.startswith("unix://"):
        print(url)
    else:
        print("none")
except Exception:
    print("unreadable")' 2> /dev/null) || upstreamStore=unreadable
[ "$upstreamStore" != unreadable ] \
  || die "the nix store did not say where its daemon is, so the untrusting proxy cannot stand in front of it. Make sure 'nix store info --json' answers."

root=$(checkout_top)
gitdir=$(sgit -C "$root" rev-parse --path-format=absolute --git-common-dir)
user=$(id -un)

# The hash of the path joins the flattened name, because flattening
# slashes to dashes can give two checkouts one name. The port and the
# bridge derive from the same hash, so whatever shares a private home
# shares a port too.
rootHash=$(printf %s "$root" | sha256sum | cut -c1-8)
profile="$HOME/$dataDir/profiles/${root//\//-}-$rootHash"
home="$profile/home"
bridge="$HOME/$bridgeRootDir/$rootHash"
hostProxyPort=$((hostPortBase + 0x${rootHash:0:4} % hostPortCount))

# bwrap cannot bind a path that does not exist, so every shared path
# exists before it starts. umask 007 makes each file 0660 and each
# directory 2770, so the operator and the sandbox user reach each
# other's state through the group whichever of them made it. It also
# keeps the nix proxy socket, which nix makes 0666, from a third user.
umask 007
mkdir -p "$home/$stateDir" "$HOME/$agentStateDir" "$HOME/$bridgeRootDir" "$bridge" "$HOME/$shareDir"
for p in $sharedCaches; do
  case "$p" in
    */)
      mkdir -p "$HOME/$cacheDir/shared/$p" "$home/$p"
      ;;
    *)
      mkdir -p "$HOME/$cacheDir/shared/$(dirname "$p")" "$home/$(dirname "$p")"
      touch "$HOME/$cacheDir/shared/$p" "$home/$p"
      ;;
  esac
done
# A private path whose name carries an extension is a file.
for f in $agentPrivatePaths; do
  case "$f" in
    *.*) touch "$home/$stateDir/$f" ;;
    *) mkdir -p "$home/$stateDir/$f" ;;
  esac
done
mkdir -p "$home/.config/git"

# The ssh client config, written only when the sandbox declares a host.
# One IdentityFile line per key in the key directory; a public half is
# not a key. It is written to a scratch name and moved into place,
# because the file is bound into every running sandbox. ssh refuses a
# config the group can write, so 0640.
identities=
if [ -n "$sshConfigTemplate" ]; then
  for key in "$HOME/$sshKeyDir"/*; do
    case "$key" in
      *.pub) continue ;;
    esac
    [ -f "$key" ] || continue
    identities="$identities  IdentityFile ~/$sshKeyDir/${key##*/}"$'\n'
  done
  next="$HOME/$sshConfigFile.$$"
  awk -v ids="$identities" '$0 == "@IDENTITIES@" { printf "%s", ids; next } { print }' \
    "$sshConfigTemplate" > "$next"
  chmod 640 "$next"
  mv "$next" "$HOME/$sshConfigFile"
  touch "$HOME/$sshKnownHosts"
fi

# A password file naming the user with the private home, so `~` expands
# to it, and the overflow uid, so a listing of the store shows a name.
# Moved into place, because a running session reads the old inode.
passwd="$profile/passwd"
printf '%s:x:%s:%s::%s:/bin/sh\nnobody:x:%s:%s::/:/bin/sh\n' \
  "$user" "$(id -u)" "$(id -g)" "$home" "$overflowId" "$overflowId" > "$passwd.$$"
mv "$passwd.$$" "$passwd"

# One session per checkout, decided by a lock and not by probing the
# port: two launches started together both find the port free. The
# kernel releases the lock when the last descriptor closes, so every
# child is started with both closed.
exec 9> "$profile/lock"
flock -n 9 \
  || die "a $name session is already running for this checkout. One session per checkout."
# A second lock on the port, because two checkouts can hash to one port.
exec 8> "$HOME/$bridgeRootDir/port-$hostProxyPort.lock"
flock -n 8 \
  || die "another checkout's session holds port $hostProxyPort. Wait for it to end, or move this checkout to a different path."

# The proxy config is per session, because the port is. LogLevel Connect
# logs every request and every refusal by name, to stdout, which goes to
# the log below. tinyproxy resolves the name on the host side, so the
# sandbox needs no resolver.
proxyConf="$profile/tinyproxy.conf"
{
  cat << EOF
Port $hostProxyPort
Listen $loopback
Allow $loopback
Timeout $proxyIdleTimeoutSeconds
Filter "$proxyFilter"
FilterType ere
FilterDefaultDeny Yes
DisableViaHeader Yes
LogLevel Connect
EOF
  for port in $connectPorts; do
    echo "ConnectPort $port"
  done
} > "$proxyConf"

# The account of what left the sandbox. It sits outside every read-write
# bind, so a session cannot truncate it, and it is appended to, so the
# next launch cannot erase what the last one sent.
log="$profile/proxy.log"
printf '=== %s %s ===\n' "$(date -Is)" "$root" >> "$log"

proxyPid=
bridgePid=
nixProxyPid=
# Installed before anything starts, so an interrupt cannot leave a proxy
# running with no session behind it.
trap 'kill $proxyPid $bridgePid $nixProxyPid 2>/dev/null || true' EXIT

# Waits until a background process has done what the caller needs, or
# has died, or the time is up.
# Arguments: the pid, the seconds to wait, the test command.
# Returns: 0 when the test passed.
wait_for() {
  local pid=$1 deadline=$((SECONDS + $2))
  shift 2
  while [ "$SECONDS" -lt "$deadline" ]; do
    "$@" && return 0
    # A process that died is a zombie until it is reaped, and a zombie
    # takes signal 0, so the state is read instead.
    grep -qs '^State:.[^Z]' "/proc/$pid/status" || return 1
    sleep 0.1
  done
  return 1
}

# Whether our own tinyproxy holds the port. The port lock binds one
# account, so another account's session can answer on the same port. So
# the test is on the socket: one of the listening inodes on the port
# must be open in our process.
proxy_owns_port() {
  local hexPort inode fd
  hexPort=$(printf '%04X' "$hostProxyPort")
  while read -r inode; do
    for fd in /proc/"$proxyPid"/fd/*; do
      [ "$(readlink "$fd" 2> /dev/null)" = "socket:[$inode]" ] && return 0
    done
  done < <(awk -v p=":$hexPort" '$4 == "0A" && $2 ~ p "$" { print $10 }' /proc/net/tcp)
  return 1
}
{ tinyproxy -d -c "$proxyConf" 8>&- 9>&- & } >> "$log" 2>&1
proxyPid=$!
wait_for "$proxyPid" "$startTimeoutSeconds" proxy_owns_port \
  || die "tinyproxy did not come up on $loopback:$hostProxyPort; its output is in $log"

# tinyproxy cannot listen on a unix socket, so socat bridges the port to
# the socket the sandbox connects to. This is the one path out.
rm -f "$bridge/proxy.sock"
{ socat UNIX-LISTEN:"$bridge/proxy.sock",fork,unlink-early \
  TCP:"$loopback":"$hostProxyPort" 8>&- 9>&- & } >> "$log" 2>&1
bridgePid=$!
wait_for "$bridgePid" "$startTimeoutSeconds" test -S "$bridge/proxy.sock" \
  || die "the proxy bridge did not bind $bridge/proxy.sock; its output is in $log"

# The untrusting proxy in front of the nix daemon. It serves the session
# as an untrusted client: a setting that turns the build sandbox off or
# sets a hook is dropped here and never forwarded. Its socket sits
# beside the bridge and not in it, outside every bind, so the session
# cannot replace it. Only the socket mode forces the trust; with --stdio
# nix forwards the raw stream and the client keeps the trust of the
# account the proxy runs as. The upstream is named in NIX_REMOTE and not
# with --store, because the proxy sends every setting on its command
# line to the real daemon, which refuses `store` from an untrusted
# account.
nixProxy=
if [ "$upstreamStore" != none ]; then
  nixProxy="$HOME/$bridgeRootDir/$rootHash.nix-daemon.sock"
  rm -f "$nixProxy"
  { NIX_REMOTE="$upstreamStore" NIX_DAEMON_SOCKET_PATH="$nixProxy" nix \
    --extra-experimental-features "nix-command daemon-trust-override" \
    daemon --force-untrusted 8>&- 9>&- & } >> "$profile/nix-daemon.log" 2>&1
  nixProxyPid=$!
  wait_for "$nixProxyPid" "$startTimeoutSeconds" test -S "$nixProxy" \
    || die "the untrusting nix daemon proxy did not bind $nixProxy; its output is in $profile/nix-daemon.log"
fi

echo "=== $name: $agentName ==="
echo "  Checkout: $root"
echo "  Home:     $home  (private to this checkout)"
echo "  User:     $user"
echo ""
echo "  Mounts, host path first, ~ the private home:"
echo "    RW  $root"
case "$gitdir" in
  "$root"/*) ;;
  *) echo "    RW  $gitdir  (git common dir; config, hooks and pointers read-only)" ;;
esac
if [ -n "$agentReadOnlyPaths$agentPrivatePaths" ]; then
  echo "    RW  ~/$agentStateDir  at ~/$stateDir  (the agent's own; carries its login)"
  echo "        RO  ${agentReadOnlyPaths// /,}  (shared by every checkout)"
  echo "        RW  ${agentPrivatePaths// /,}  (private to this checkout)"
fi
for p in $sharedCaches; do
  echo "    RW  ~/$cacheDir/shared/$p  at ~/$p  (shared by every checkout)"
done
echo "    RW  ~/$shareDir  (files from the operator)"
echo "    RO  ~/$configDir ~/.gitconfig /etc/nix"
if [ -n "$credentialSummary" ]; then
  echo "        tokens: $credentialSummary"
fi
if [ -n "$sshConfigTemplate" ]; then
  echo "    RO  ~/.ssh/config  (hosts: $sshHostNames)"
  [ -n "$identities" ] || echo "        there is no key in ~/$sshKeyDir, so no host answers"
  echo "    RW  ~/$sshKnownHosts"
fi
if [ -n "$nixProxy" ]; then
  echo "    RO  /nix  (daemon socket: the untrusting proxy)"
else
  echo "    RO  /nix  (no daemon)"
fi
echo "    RW  /tmp  (tmpfs, $((tmpfsSize / 1024 / 1024)) MiB)"
if [ "$board" -eq 1 ]; then
  echo "    RW  /dev  (the host's, --board)"
  echo "    RO  /sys"
else
  echo "        no host devices; add --board to reach a board plugged in here"
fi
if [ "$write" -eq 1 ]; then
  echo "    RO  ~/$writeConfigDir  (--write: ${writeCredentials// /,})"
elif [ -n "$writeCredentials" ]; then
  echo "        no write tokens; add --write to bind them"
fi
echo "  Absent:   $HOME apart from the paths above, operator keys,"
echo "            SSH agent, host tokens, everything else"
echo "  Network:  none; egress only through the allowlist proxy"
echo "  Log:      $log"
if [ -n "$overlay" ]; then
  echo "  Overlay:  ~/$overlayFile: ${overlay//$'\n'/, }"
fi
echo ""

# The session draws over the terminal, so the launcher waits until the
# operator has read the onboarding and the banner.
if [ -t 0 ]; then
  read -r -p "Press Enter to start the session, or Ctrl-C to stop. " _
fi

# The launcher stays in the foreground, so the trap reaps the proxies
# when the session ends. The lock descriptors stay with this shell.
#
# On a terminal, the session runs on a pty of its own that script relays
# to the operator's. A process that holds the operator's terminal can
# read what is typed there after the session and push characters into
# the operator's shell with TIOCSTI, and no bind can deny it a terminal
# it already holds as stdin. With the relay, both reach only the inner
# pty, which closes when the session ends.
#
# script joins its arguments unquoted and runs them with $SHELL -c, and
# sudo sets SHELL to the login shell of the sandbox user, which can be
# nologin. So the command is quoted here and bash is named.
sandboxCmd=("$sandbox" run "$root" "$gitdir" "$home" "$passwd" "$bridge" "$nixProxy" "$user"
  "$board" "$write" "$tmpfsSize" "$shmSize" "$@")
if [ -t 0 ]; then
  SHELL="$BASH" script -qefc "exec $(printf '%q ' "${sandboxCmd[@]}")" /dev/null 8>&- 9>&-
else
  "${sandboxCmd[@]}" 8>&- 9>&-
fi
