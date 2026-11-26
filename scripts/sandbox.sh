# The inside of the sandbox: which host paths the session sees and how,
# its environment, and the bwrap invocation that puts it there. The
# namespace is the whole protection.
#
# lib/sandbox.nix prepends the values this reads, then common.sh. The
# session program passes the rest. The mode is `run`, or `print`, which
# builds the same invocation and prints it instead, so the hardening
# check can assert on the arguments a session really gets.

mode=$1
root=$2
gitdir=$3
home=$4
passwd=$5
bridge=$6
nixProxy=$7
user=$8
board=$9
write=${10}
tmpfsSize=${11}
shmSize=${12}
shift 12

# --- git ---------------------------------------------------------------
#
# The session commits, so the repository is read-write. But a hook runs
# on the host as the operator at their next git command, the config
# names the directory git takes hooks from, and the pointer files name
# the repository git reads at all. Writing any of them is running code
# outside the namespace, and no branch diff shows it. So in every admin
# directory the session uses, `config`, `config.worktree`, `hooks`,
# `commondir` and `gitdir` are read-only over the read-write bind, and
# so is each `.git` file in a working tree.
#
# A worktree keeps its repository in a common dir outside the tree,
# which is bound when it is.
gitBinds=()
gitdirTop=
case "$gitdir" in
  "$root"/*) ;;
  *)
    gitBinds=(--bind "$gitdir" "$gitdir")
    gitdirTop=$gitdir
    ;;
esac

# `pinned` holds every directory that is a mount point. A common dir
# inside the checkout is bound onto itself first, because the chain
# below would bind it later, and a later bind of a directory covers
# every bind made inside it before.
declare -A pinned=()

# The working trees the session works in: the checkout, and with
# `allWorktrees` every other working tree of the repository. Each other
# tree is bound read-write before any git bind, so that it covers none
# of them, and each has an admin dir the session writes.
trees=()
owns=()
treeBinds=()
while IFS= read -r -d '' tree; do
  trees+=("$tree")
  owns+=("$(sgit -C "$tree" rev-parse --path-format=absolute --git-dir)")
  if [ "$tree" != "$root" ]; then
    treeBinds+=(--bind "$tree" "$tree")
    pinned[$tree]=1
  fi
done < <(session_trees "$root")

# The common dir also holds the admin dir of every worktree, which the
# operator's git reads there. A read-only bind of the whole directory
# keeps the session from making or renaming one, and the admin dir of
# each working tree of the session is bound back read-write over it. A
# directory bind shows each file the host renames into it, so the admin
# dirs left read-only need no watch, and a host git command in such a
# worktree does not stop this session.
if [ -d "$gitdir/worktrees" ]; then
  if [ -z "$gitdirTop" ]; then
    gitBinds+=(--bind "$gitdir" "$gitdir")
    pinned[$gitdir]=1
  fi
  gitBinds+=(--ro-bind "$gitdir/worktrees" "$gitdir/worktrees")
  pinned[$gitdir/worktrees]=1
  for own in "${owns[@]}"; do
    case "$own" in
      "$gitdir/worktrees/"*)
        gitBinds+=(--bind "$own" "$own")
        pinned[$own]=1
        ;;
    esac
  done
fi

# The onboarding made each name below. One that is missing stops the
# launch, because a name left free is one the session could make.
notReady="Run 'nix run .#onboarding' in this checkout, which makes it."
protected=()
declare -A isProtected=()
protect() {
  [ -z "${isProtected[$1]:-}" ] || return 0
  protected+=("$1")
  isProtected[$1]=1
}
while IFS= read -r -d '' dir; do
  required=("$dir/commondir" "$dir/config.worktree")
  [ ! -f "$dir/config" ] || required+=("$dir/config" "$dir/hooks")
  for p in "${required[@]}"; do
    [ -e "$p" ] \
      || die "$p is missing, so the session could make it and send the operator's git to a config of its own. $notReady"
    protect "$p"
  done
  [ ! -f "$dir/gitdir" ] || protect "$dir/gitdir"
done < <(git_admin_dirs "$gitdir" "${owns[@]}")

# The .git file of each working tree and of its submodules, and the
# hooks directory git uses there. core.hooksPath can send git to a
# directory inside a working tree, which the session writes, so the
# directory is asked for and not assumed.
for top in "${trees[@]}"; do
  while IFS= read -r -d '' tree; do
    [ ! -f "$tree/.git" ] || protect "$tree/.git"
    hooks=$(sgit -C "$tree" rev-parse --path-format=absolute --git-path hooks) \
      || die "git cannot name the hooks directory of $tree, so the sandbox cannot protect it."
    case "$hooks" in
      "$top"/* | "$gitdir"/*) ;;
      *) continue ;;
    esac
    [ -d "$hooks" ] \
      || die "the hooks directory $hooks is missing, so the session could fill it. $notReady"
    protect "$hooks"
  done < <(git_worktrees "$top")
done

# A read-only bind holds only the path it covers, and the kernel lets a
# session rename the directory that holds it. A gitdir renamed aside and
# copied back to its old name would carry a config the session can
# write. The kernel refuses to rename a mount point, so every directory
# between a protected path and the bind that holds it is bound onto
# itself, outermost first. The checkout of a submodule is one of those
# directories, so a git command that would remove it from inside fails
# with a busy device, and the operator runs that command on the host.
for p in "${protected[@]}"; do
  chain=()
  dir=${p%/*}
  while [ -n "$dir" ] && [ "$dir" != "$root" ] && [ "$dir" != "$gitdirTop" ] && [ -z "${pinned[$dir]:-}" ]; do
    pinned[$dir]=1
    chain=("$dir" "${chain[@]}")
    dir=${dir%/*}
  done
  for dir in "${chain[@]}"; do
    gitBinds+=(--bind "$dir" "$dir")
  done
done
for p in "${protected[@]}"; do
  gitBinds+=(--ro-bind "$p" "$p")
done

# --- devices -----------------------------------------------------------
#
# By default the sandbox takes bwrap's own /dev, a tmpfs with a fixed
# node set, so no probe and no disk answers. With the board flag the
# host's /dev is bound whole, and /sys read-only, because a debug probe
# is enumerated through sysfs before its node is opened.
#
# The whole directory and not the probe's nodes: a replug makes udev
# remove and recreate them, and a bind of a removed node keeps the dead
# one. The cost is that the session reaches every device on the machine,
# held back only by the node permissions, which is why this is a flag.
# A tmpfs takes /dev/shm back, so no host shm segment is in reach.
devMount=(--dev /dev --size "$shmSize" --tmpfs /dev/shm)
if [ "$board" -eq 1 ]; then
  devMount=(--dev-bind /dev /dev --ro-bind /sys /sys --size "$shmSize" --tmpfs /dev/shm)
fi

# --- agent state -------------------------------------------------------
#
# The agent's own state directory is bound whole and read-write, because
# the agent replaces its credential file by renaming over it, which a
# single-file bind cannot survive. It is the agent's and not the
# operator's, so the sandbox user never holds the operator's login.
# What every checkout's next session reads is bound back read-only over
# it, so one session cannot run in another through a setting, a plugin
# or a skill. What belongs to this checkout is bound back read-write
# from the private home.
stateBinds=(--bind "$HOME/$agentStateDir" "$home/$stateDir")
for f in $agentReadOnlyPaths; do
  stateBinds+=(--ro-bind "$HOME/$agentStateDir/$f" "$home/$stateDir/$f")
done
for f in $agentPrivatePaths; do
  stateBinds+=(--bind "$home/$stateDir/$f" "$home/$stateDir/$f")
done
# State the agent records by its absolute host path.
for f in $agentHostPaths; do
  stateBinds+=(--ro-bind "$HOME/$agentStateDir/$f" "$HOME/$agentStateDir/$f")
done
# An agent with no system-prompt flag reads the sandbox facts from a
# file in its state directory.
if [ -n "$promptBindSrc" ]; then
  stateBinds+=(--ro-bind "$promptBindSrc" "$home/$stateDir/$promptBindTarget")
fi
# What the consumer's flake gives every session, each a store path
# bound over a name the loop above made read-only.
for o in $agentOverlays; do
  stateBinds+=(--ro-bind "${o%%=*}" "$home/$stateDir/${o#*=}")
done

# --- nix daemon --------------------------------------------------------
#
# The session reaches the daemon only through the untrusting proxy,
# bound over the real socket. A read-only bind does not stop a
# connection to a socket, so with no proxy a real socket is covered.
nixDaemonBind=()
if [ -n "$nixProxy" ]; then
  nixDaemonBind=(--bind "$nixProxy" "$nixDaemonSocket")
elif [ -e "$nixDaemonSocket" ]; then
  nixDaemonBind=(--ro-bind /dev/null "$nixDaemonSocket")
fi

# --- shared paths ------------------------------------------------------
cacheBinds=()
for p in $sharedCaches; do
  cacheBinds+=(--bind "$HOME/$cacheDir/shared/${p%/}" "$home/${p%/}")
done

sshBinds=()
if [ -n "$sshConfigFile" ]; then
  sshBinds=(
    --ro-bind "$HOME/$sshConfigFile" "$home/.ssh/config"
    --bind "$HOME/$sshKnownHosts" "$home/$sshKnownHosts"
  )
fi

writeBind=()
if [ "$write" -eq 1 ]; then
  writeBind=(--ro-bind "$HOME/$writeConfigDir" "$home/$writeConfigDir")
fi

# --- environment -------------------------------------------------------
#
# A credential is read from the config dir, or on a write launch from
# the write dir when it has a token there.
# Arguments: the name of the credential.
credential_dir() {
  if [ "$write" -eq 1 ] && [[ " $writeCredentials " == *" $1 "* ]]; then
    printf '%s\n' "$home/$writeConfigDir/credentials"
  else
    printf '%s\n' "$home/$configDir/credentials"
  fi
}

# The git settings cross as GIT_CONFIG_* variables. The helper list is
# emptied first, so a helper the operator's ~/.gitconfig names does not
# run. Each credential that answers git is one helper for its host.
#
# Automatic gc and maintenance are off and run on the host instead. A gc
# expires the reflogs of every worktree, the session cannot write those
# of the others, and the failed run leaves a gc.log that stops every
# automatic gc in the repository for a day.
gitEnv=()
gitSettings=0
git_setting() {
  gitEnv+=(--setenv "GIT_CONFIG_KEY_$gitSettings" "$1" --setenv "GIT_CONFIG_VALUE_$gitSettings" "$2")
  gitSettings=$((gitSettings + 1))
}
if [ -n "$gitHost" ]; then
  git_setting "url.https://$gitHost/.insteadOf" "ssh://git@$gitHost/"
  git_setting "url.https://$gitHost/.insteadOf" "git@$gitHost:"
fi
git_setting credential.helper ""
for c in $gitCredentials; do
  git_setting credential.helper \
    "$credentialHelper ${c#*:} $(credential_dir "${c%%:*}")/${c%%:*}"
done
git_setting gc.auto 0
git_setting maintenance.auto false
gitEnv+=(--setenv GIT_CONFIG_COUNT "$gitSettings")

# A credential that crosses as a variable is read inside the namespace,
# from the read-only bind, by the shell that starts the agent. So the
# token is on no command line and in no environment on the host.
secrets=()
for c in $envCredentials; do
  file=${c#*=}
  secrets+=("${c%%=*}" "$(credential_dir "${file%.*}")/$file")
done

# ZELLIJ and TMUX reach the session when the terminal runs in that
# multiplexer. Claude Code reads them to keep a renderer off that the
# multiplexer draws wrong. TMUX names a socket no bind reaches, so the
# session learns only a path.
multiplexerEnv=()
for v in ZELLIJ TMUX; do
  if [ -n "${!v+set}" ]; then
    multiplexerEnv+=(--setenv "$v" "${!v}")
  fi
done

# --- the invocation ----------------------------------------------------
#
# No --share-net: the namespace keeps only loopback. Inside, socat
# serves the proxy socket on that loopback, and one listener per bridge
# for a client that ignores the proxy variables, then the agent's run
# script starts. The inner script is single-quoted on purpose: its
# parameters expand in the sandbox shell.
#
# bwrap runs under an empty environment, because it becomes pid 1 and
# /proc/1/environ is world-readable. It is the pinned env and not the
# one on PATH. The child reads only what --setenv gives after
# --clearenv.
#
# --disable-userns stops the session making a further user namespace,
# in which it would hold capabilities over its own mount view. It needs
# the explicit --unshare-user, because --unshare-all only tries.
# --cap-drop ALL is stated and not trusted: bwrap drops capabilities by
# the launcher's privilege.
#
# Each writable tmpfs takes a size, because bwrap leaves it at half of
# RAM. The root is remounted read-only last, so a write outside the
# binds fails instead of vanishing with the namespace.
statusFd=STATUS_FD
if [ "$mode" = run ]; then
  # A read-only bind lasts only as long as the file under it. A host
  # git command that rewrites a config renames a new file over the old
  # one, and the kernel then detaches the bind in every other
  # namespace. rebind.py watches the protected paths from outside and
  # binds each replacement read-only again. bwrap tells it the
  # session's pid on this descriptor and closes it when the session
  # ends.
  exec {statusFd}> >("$python" "$rebind" "${protected[@]}")
fi

# shellcheck disable=SC2016
innerScript='
  bridgeDir=$1 proxyPort=$2 loopback=$3 run=$4 bridges=$5
  shift 5
  {
    socat TCP4-LISTEN:"$proxyPort",bind="$loopback",reuseaddr,fork \
      UNIX-CONNECT:"$bridgeDir"/proxy.sock &
    while [ "$bridges" -gt 0 ]; do
      socat TCP4-LISTEN:"$2",bind="$1",reuseaddr,fork \
        PROXY:"$loopback":"$3":"$2",proxyport="$proxyPort" &
      shift 3
      bridges=$((bridges - 1))
    done
  } >> "$bridgeDir"/listeners.log 2>&1
  secrets=$1
  shift
  while [ "$secrets" -gt 0 ]; do
    if [ -r "$2" ]; then
      export "$1=$(cat "$2")"
    fi
    shift 2
    secrets=$((secrets - 2))
  done
  exec "$run" "$@"
'

# One loopback, port and host per bridge, for the loop in the inner
# script.
read -r -a listeners <<< "$bridgeListeners"

cmd=(
  "$env" -i "$bwrapBin"
  --die-with-parent
  --unshare-all
  --unshare-user
  --disable-userns
  --cap-drop ALL
  --json-status-fd "$statusFd"

  --proc /proc
  "${devMount[@]}"
  --size "$tmpfsSize" --tmpfs /tmp
  --dir /var
  --dir /run
  --dir /usr/bin
  --dir /bin
  --dir /etc/ssl/certs

  --ro-bind "$hosts" /etc/hosts
  --ro-bind "$passwd" /etc/passwd
  --ro-bind /etc/group /etc/group
  --ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf
  --ro-bind-try /etc/nix /etc/nix
  --ro-bind "$caBundle" /etc/ssl/certs/ca-bundle.crt
  --symlink /etc/ssl/certs/ca-bundle.crt /etc/ssl/certs/ca-certificates.crt
  --symlink "$env" /usr/bin/env
  --symlink "$bash" /bin/sh
  --symlink "$bash" /bin/bash

  --ro-bind /nix /nix
  "${nixDaemonBind[@]}"

  --bind "$root" "$root"
  "${treeBinds[@]}"
  "${gitBinds[@]}"
  --bind "$home" "$home"
  "${stateBinds[@]}"
  "${cacheBinds[@]}"
  --bind "$HOME/$shareDir" "$home/$shareDir"
  --bind "$bridge" "$bridgeDir"
  --ro-bind "$gitConfig" "$home/.config/git/config"
  --ro-bind-try "$HOME/.gitconfig" "$home/.gitconfig"
  --ro-bind-try "$HOME/$configDir" "$home/$configDir"
  "${writeBind[@]}"
  "${sshBinds[@]}"

  --clearenv
  --setenv TERM "${TERM:-dumb}"
  "${multiplexerEnv[@]}"
  --setenv LANG "${LANG:-C.UTF-8}"
  --setenv HOME "$home"
  --setenv USER "$user"
  --setenv PATH "$path"
  --setenv CARGO_NET_GIT_FETCH_WITH_CLI true
  --setenv SANDBOX_ALL_WORKTREES "$allWorktrees"
  "${gitEnv[@]}"
  --setenv NIX_SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt
  --setenv SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt
  --setenv NIX_CONFIG "experimental-features = nix-command flakes"
  --setenv HTTP_PROXY "$proxyUrl"
  --setenv HTTPS_PROXY "$proxyUrl"
  --setenv http_proxy "$proxyUrl"
  --setenv https_proxy "$proxyUrl"
  --setenv NO_PROXY "$loopback,localhost"
  --setenv no_proxy "$loopback,localhost"

  --remount-ro /
  --chdir "$root"
  "$bash" -c "$innerScript" sandbox
  "$bridgeDir" "$proxyPort" "$loopback" "$agentRun" "$bridgeCount" "${listeners[@]}"
  "${#secrets[@]}" "${secrets[@]}"
  "$@"
)

if [ "$mode" = print ]; then
  printf '%q ' "${cmd[@]}"
  printf '\n'
  exit 0
fi

# The lock descriptors of the session program are closed on the way in,
# so the session holds no handle on a host file no bind reaches.
exec "${cmd[@]}" 8>&- 9>&-
