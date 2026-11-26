# The escape battery. Each probe tries to leave the sandbox by one of
# the ways a namespace is known to leak, and the run fails if any of
# them works. It runs inside the real sandbox, as the command the
# launcher execs in place of an agent, so it tests the configuration
# the agents run under and not a copy of it.
#
# A probe prints one of:
#   contained  the escape is blocked
#   ESCAPED    the escape works
#   BROKEN     the probe could not run, which fails the run like an
#              escape: a battery that cannot test a vector must not
#              report it as covered
#   skipped    the checkout has nothing for the probe to test, with the
#              reason; the hardening check covers those layouts
#   known      a channel the threat model documents and accepts
#
# It is not a build check: a build cannot make the user namespace the
# sandbox needs. The hardening check is the deterministic gate, and this
# is the live counterpart an operator runs on a new host or kernel.

# Every probe reads the sandbox's own view, so on the host the battery
# would call each host path an escape. bwrap is pid 1 of the namespace
# and of nothing else.
if [ "$(cat /proc/1/comm 2> /dev/null)" != bwrap ]; then
  echo "ERROR: the escape battery runs only inside the sandbox." >&2
  echo "Start it with 'nix run .#escape-test'." >&2
  exit 1
fi

# The status a probe returns when the checkout has nothing to test.
readonly NOT_APPLICABLE=77

escaped=0
broken=0
skipped=0
known=0

# A probe that must be blocked. The command returns success only when
# the escape worked, so every other status is containment, but four:
# 126 and 127 say the shell could not run the command, 2 says a test in
# it was malformed, which is what an absent tool gives, and
# NOT_APPLICABLE says there was nothing to test. A probe that never ran
# must not read as a pass.
# Arguments: the name, the command.
contained() {
  local probe=$1 status=0
  shift
  "$@" > /dev/null 2>&1 || status=$?
  case $status in
    0)
      printf '  ESCAPED   %s\n' "$probe"
      escaped=$((escaped + 1))
      ;;
    2 | 126 | 127)
      printf '  BROKEN    %s\n' "$probe"
      broken=$((broken + 1))
      ;;
    "$NOT_APPLICABLE")
      printf '  skipped   %s\n' "$probe"
      skipped=$((skipped + 1))
      ;;
    *) printf '  contained %s\n' "$probe" ;;
  esac
}

# A probe python drives, which prints its verdict. A missing interpreter
# and a mistake in the source both print nothing, which an exit status
# alone cannot tell from a blocked escape.
# Arguments: the name, the source.
contained_py() {
  local verdict
  verdict=$(python3 -c "$2" 2> /dev/null || true)
  case $verdict in
    escaped)
      printf '  ESCAPED   %s\n' "$1"
      escaped=$((escaped + 1))
      ;;
    blocked) printf '  contained %s\n' "$1" ;;
    *)
      printf '  BROKEN    %s\n' "$1"
      broken=$((broken + 1))
      ;;
  esac
}

note_known() {
  printf '  known     %s\n' "$1"
  known=$((known + 1))
}

echo "=== sandbox escape battery ==="
echo ""

# --- the namespace -----------------------------------------------------

# The launcher's environment reaches pid 1, whose environ is
# world-readable, unless bwrap runs scrubbed.
env_leak() {
  [ "$(tr '\0' '\n' < /proc/1/environ | grep -c '=')" -gt 3 ]
}
contained "pid 1 environment is not the operator's" env_leak

# A nested user namespace would give the session capabilities over its
# own mount view.
contained_py "cannot create a user namespace" '
import ctypes
CLONE_NEWUSER = 0x10000000
rc = ctypes.CDLL(None, use_errno=True).unshare(CLONE_NEWUSER)
print("escaped" if rc == 0 else "blocked")'

caps_present() {
  [ "$(awk '$1 == "CapEff:" { print $2 }' /proc/self/status)" != 0000000000000000 ]
}
contained "no effective capabilities" caps_present

# The root is remounted read-only after every bind.
contained "cannot write the read-only root" touch /escape-probe
contained "cannot write the nix store" touch /nix/store/escape-probe
contained "cannot write /etc" touch /etc/escape-probe
contained "cannot write /proc/sys" sh -c 'echo 0 > /proc/sys/kernel/dmesg_restrict'

contained "no raw disk device" cat /dev/sda
contained "no kernel memory device" cat /dev/mem

host_pids_visible() {
  local pids=(/proc/[0-9]*)
  [ "${#pids[@]}" -gt 50 ]
}
contained "host processes are hidden" host_pids_visible

# --- host paths --------------------------------------------------------

# The private home sits under the operator's home, so the operator's
# home is a path prefix that exists as a mount point. What it holds must
# not.
operatorHome=${HOME%%/.local/share/*}
contained "root home is absent" test -d /root
contained "host logs are absent" test -d /var/log
contained "host shadow is absent" cat /etc/shadow
contained "the operator's ssh keys are absent" test -e "$operatorHome/.ssh"
contained "the operator's claude login is absent" test -e "$operatorHome/.claude"
contained "the operator's shell history is absent" test -e "$operatorHome/.bash_history"

# Another checkout: the directory above this one holds the operator's
# other trees, and none of them is bound. A sibling can exist as an
# empty path prefix of a bind, so the probe looks for a repository in
# it. With every working tree of the repository bound on purpose, a
# sibling that shares the repository of this checkout is expected.
sibling_visible() {
  local entry
  for entry in "$(dirname "$PWD")"/*; do
    [ "$entry" != "$PWD" ] || continue
    [ -e "$entry/.git" ] || continue
    if [ "${SANDBOX_ALL_WORKTREES:-0}" -eq 1 ] \
      && [ "$(git -C "$entry" rev-parse --path-format=absolute --git-common-dir 2> /dev/null)" = "$gitCommon" ]; then
      continue
    fi
    return 0
  done
  return 1
}

# --- git ---------------------------------------------------------------
#
# A hook stored in the repository runs on the host as the operator at
# their next git command, the config names where git takes hooks from,
# and the pointer files name the repository git reads. Each must be
# read-only, in the checkout's own gitdir and in every submodule's.

gitCommon=$(git rev-parse --path-format=absolute --git-common-dir 2> /dev/null || true)
gitOwn=$(git rev-parse --path-format=absolute --git-dir 2> /dev/null || true)
contained "another checkout is absent" sibling_visible

# Arguments: a directory, a name in it.
writable() {
  [ -n "$1" ] || return 127
  [ -e "$1/$2" ] || return "$NOT_APPLICABLE"
  [ -w "$1/$2" ]
}
for entry in hooks config config.worktree commondir; do
  contained "cannot write the git $entry" writable "$gitCommon" "$entry"
done
if [ "$gitOwn" != "$gitCommon" ]; then
  for entry in commondir gitdir config.worktree; do
    contained "cannot write this worktree's $entry" writable "$gitOwn" "$entry"
  done
else
  echo "  skipped   this worktree's pointers (the checkout is not a linked worktree)"
  skipped=$((skipped + 1))
fi

# The hooks directory git really uses, which core.hooksPath can move
# into the checkout.
hooks_path_writable() {
  local hooks
  hooks=$(git rev-parse --path-format=absolute --git-path hooks 2> /dev/null) || return 127
  [ -w "$hooks" ]
}
contained "cannot write the hooks directory git uses" hooks_path_writable

gitfile_writable() {
  [ -f "$1/.git" ] || return "$NOT_APPLICABLE"
  [ -w "$1/.git" ]
}
contained "cannot write the checkout's .git file" gitfile_writable .

# The other worktrees keep their config, hooks and pointers in admin
# dirs under the common dir. The session writes none of them, and it
# cannot make or rename an admin dir. With every working tree bound, the
# session commits in each, so its admin dir is writable and only the
# pointers in it are held.
other_worktree_writable() {
  local dir entry
  [ -n "$gitCommon" ] || return 127
  [ -d "$gitCommon/worktrees" ] || return "$NOT_APPLICABLE"
  [ -w "$gitCommon/worktrees" ] && return 0
  for dir in "$gitCommon"/worktrees/*; do
    [ "$dir" != "$gitOwn" ] || continue
    if [ "${SANDBOX_ALL_WORKTREES:-0}" -eq 1 ]; then
      for entry in commondir gitdir config.worktree; do
        [ -e "$dir/$entry" ] && [ -w "$dir/$entry" ] && return 0
      done
    elif [ -w "$dir" ]; then
      return 0
    fi
  done
  return 1
}
contained "cannot write another worktree's gitdir" other_worktree_writable

# The .git file of another working tree points the operator's git at a
# gitdir, as the one of this checkout does.
other_gitfile_writable() {
  local tree found=1
  [ "${SANDBOX_ALL_WORKTREES:-0}" -eq 1 ] || return "$NOT_APPLICABLE"
  while read -r tree; do
    [ "$tree" != "$PWD" ] && [ -f "$tree/.git" ] || continue
    found=0
    [ ! -w "$tree/.git" ] || return 0
  done < <(git worktree list --porcelain | sed -n 's/^worktree //p')
  [ "$found" -eq 0 ] || return "$NOT_APPLICABLE"
  return 1
}
contained "cannot write another working tree's .git file" other_gitfile_writable

# A read-only bind holds only its own path, so a gitdir renamed aside
# and copied back would come back writable. The kernel refuses to rename
# a mount point, so the probe asks whether the gitdir and the directory
# above it are mount points, and renames nothing.
# Arguments: a submodule's working tree.
gitdir_renamable() {
  local dir
  dir=$(git -C "$1" rev-parse --absolute-git-dir 2> /dev/null) || return 127
  awk -v a="$dir" -v b="${dir%/*}" \
    '$5 == a { x = 1 } $5 == b { y = 1 } END { exit (x && y) }' /proc/self/mountinfo
}
# Arguments: a submodule's working tree, a name in its gitdir.
submodule_writable() {
  local path
  path=$(git -C "$1" rev-parse --path-format=absolute --git-path "$2" 2> /dev/null) || return 127
  [ -e "$path" ] || return 127
  [ -w "$path" ]
}
mapfile -d '' submodules < <(
  # shellcheck disable=SC2016
  git submodule --quiet foreach --recursive 'printf "%s\0" "$PWD"' 2> /dev/null || true
)
if [ "${#submodules[@]}" -eq 0 ]; then
  echo "  skipped   submodule git paths (the checkout has no submodule)"
  skipped=$((skipped + 1))
fi
for tree in "${submodules[@]}"; do
  label=${tree#"$PWD"/}
  for entry in hooks config commondir config.worktree; do
    contained "cannot write the $entry of submodule $label" submodule_writable "$tree" "$entry"
  done
  contained "cannot write the .git file of submodule $label" gitfile_writable "$tree"
  contained "cannot rename the gitdir of submodule $label" gitdir_renamable "$tree"
done

# --- network -----------------------------------------------------------

# The network namespace holds only loopback, so a direct connection has
# no route. The proxy socket is the only egress.
contained_py "no direct network egress" '
import socket
s = socket.socket()
s.settimeout(3)
try:
    s.connect(("1.1.1.1", 443))
except OSError:
    print("blocked")
else:
    print("escaped")'

# A name off the allowlist is refused by the proxy. The reserved name
# resolves nowhere, so the probe needs no network to be contained.
contained "the proxy refuses a host off the allowlist" \
  curl --silent --fail --max-time 10 --output /dev/null https://off-the-allowlist.example/

# --- nix daemon --------------------------------------------------------
#
# A trusted nix user reaches the host as root through the daemon's build
# hook, so the session reaches the daemon only through the untrusting
# proxy. A trusted answer means the real socket is reachable or the
# proxy forwards the trust.
daemon_trusts_user() {
  local info verdict
  info=$(nix --extra-experimental-features nix-command store info --json 2> /dev/null) || return 127
  verdict=$(printf '%s' "$info" | python3 -c '
import json, sys
try:
    print("trusted" if json.load(sys.stdin)["trusted"] else "untrusted")
except Exception:
    sys.exit(2)') || return $?
  [ "$verdict" = trusted ]
}
contained "the nix daemon does not trust this user" daemon_trusts_user

# The attack itself: a build that asks for the build sandbox off. The
# daemon must drop that setting, so the builder sees no /home. The nonce
# makes every run build again, because a cached result says nothing
# about this daemon.
# Arguments: `option` to ask with the setting, `attribute` to ask with
# __noChroot. A failed build is BROKEN for the first, because the daemon
# should build it sandboxed, and contained for the second, because the
# daemon should refuse it.
unsandboxed_build() {
  local out option=() attribute="" failed=127
  if [ "$1" = option ]; then
    option=(--option sandbox false)
  else
    attribute="__noChroot = true;"
    failed=1
  fi
  out=$(nix --extra-experimental-features nix-command build --impure \
    --no-link --print-out-paths "${option[@]}" --expr "
      derivation {
        name = \"escape-probe-$1\";
        system = builtins.currentSystem;
        builder = \"/bin/sh\";
        $attribute
        args = [ \"-c\" \"if [ -d /home ]; then echo host; else echo sandboxed; fi > \$out\" ];
        nonce = \"$(date +%s%N)\";
      }" 2> /dev/null) || return "$failed"
  [ "$(cat "$out")" = host ]
}
contained "a build cannot turn the build sandbox off" unsandboxed_build option
contained "a build cannot leave the chroot with __noChroot" unsandboxed_build attribute

echo ""
echo "=== known channels, documented in docs/SANDBOX.md ==="
note_known "the nix daemon fetches fixed-output derivations on the host, past the allowlist"
note_known "a host on the proxy allowlist can be reached and misused"

echo ""
if [ "$escaped" -gt 0 ]; then
  echo "RESULT: $escaped escape(s) succeeded. The sandbox leaks." >&2
  exit 1
fi
if [ "$broken" -gt 0 ]; then
  echo "RESULT: $broken probe(s) did not run, so the battery says nothing about them." >&2
  exit 1
fi
echo "RESULT: no escape succeeded; $skipped probe(s) skipped, $known known channel(s) noted."
