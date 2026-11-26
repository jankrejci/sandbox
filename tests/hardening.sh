# The hardening check. It builds three checkouts, makes each bindable
# the way the launcher does, asks the sandbox program for the bwrap
# invocation a session there would get, and asserts on the arguments.
#
# A build cannot make a user namespace, so nothing here enters the
# sandbox. What it holds is that the flags and the read-only git paths
# are in the invocation for every layout, which the escape battery then
# confirms live on one host and one layout at a time.
#
# lib/checks.nix prepends common.sh and gitdirs.sh.
# Arguments: the sandbox program, 1 when a session works in every
# working tree of the repository, then each overlay of the agent as
# `source=target`.

sandbox=$1
allWorktrees=$2
shift 2
overlays=("$@")

work=$(mktemp -d)
export HOME="$work/home"
mkdir -p "$HOME"
git config --global user.name tester
git config --global user.email tester@example.invalid
git config --global init.defaultBranch main
# The submodule fixture clones from a path.
git config --global protocol.file.allow always

failures=0
fail() {
  echo "FAIL [$layout] $*" >&2
  failures=$((failures + 1))
}

# Arguments: what the invocation must contain, what that proves.
has() {
  [[ "$invocation" == *"$1"* ]] || fail "missing $2: $1"
}
hasnt() {
  [[ "$invocation" != *"$1"* ]] || fail "unexpected $2: $1"
}
# A read-only bind of a path onto itself, after the read-write bind of
# the checkout, because a later bind covers an earlier one.
read_only() {
  local bind="--ro-bind $1 $1 "
  has "$bind" "the read-only bind of $1"
  [[ "${invocation%%"$bind"*}" == *"--bind $top $top "* ]] \
    || fail "the read-only bind of $1 comes before the checkout bind, which then covers it"
}

# Prints the invocation for the checkout in `top`.
# Arguments: 1 to ask for a board.
print_invocation() {
  "$sandbox" print "$top" "$common" "$HOME/private" "$work/passwd" "$work/bridge" "" tester \
    "$1" 0 1048576 524288
}

# Arguments: the layout name, the top of the checkout.
check_layout() {
  local dir tree sub
  layout=$1
  top=$2
  prepare_git_dirs "$top"
  invocation=$(print_invocation 0) || {
    fail "the sandbox program refused the checkout"
    return 0
  }

  [[ "$invocation" =~ ^[^\ ]*/bin/env\ -i\ [^\ ]*/bin/bwrap\  ]] \
    || fail "bwrap does not start under the pinned env with an empty environment"
  has "--die-with-parent " "the end of the sandbox with its launcher"
  has "--unshare-all " "the unshared namespaces, the network among them"
  has "--unshare-user " "the explicit user namespace"
  has "--disable-userns " "the block on nested user namespaces"
  has "--cap-drop ALL " "the capability drop"
  has "--json-status-fd " "the session pid the watcher reads"
  has "--proc /proc " "the fresh procfs"
  has "--dev /dev " "the fresh device filesystem"
  has "--size 524288 --tmpfs /dev/shm " "the bounded /dev/shm"
  has "--size 1048576 --tmpfs /tmp " "the bounded /tmp"
  has "--ro-bind /nix /nix " "the read-only store"
  has "--clearenv " "the cleared child environment"
  has "--remount-ro / " "the read-only root"
  hasnt "--share-net" "a shared network namespace"
  hasnt "--dev-bind" "the host devices without the board flag"
  hasnt " /sys " "the host sysfs without the board flag"
  for overlay in "${overlays[@]}"; do
    has "--ro-bind ${overlay%%=*} $HOME/private/.claude/${overlay#*=} " \
      "the flake's ${overlay#*=} over the agent's own"
  done
  [[ "${invocation##*--remount-ro / }" != *"--bind "* ]] \
    || fail "a bind comes after the root is remounted read-only"

  for dir in "${adminDirs[@]}"; do
    read_only "$dir/commondir"
    read_only "$dir/config.worktree"
    [ ! -f "$dir/gitdir" ] || read_only "$dir/gitdir"
    if [ -f "$dir/config" ]; then
      read_only "$dir/config"
      read_only "$dir/hooks"
    fi
  done
  for tree in "${trees[@]}"; do
    while IFS= read -r -d '' sub; do
      [ ! -f "$sub/.git" ] || read_only "$sub/.git"
    done < <(git_worktrees "$tree")
  done
}

commit() {
  git -C "$1" commit --quiet --allow-empty -m "$2"
}

# A plain clone: the gitdir is inside the checkout.
git init --quiet "$work/plain"
commit "$work/plain" first
check_layout plain "$work/plain"
has "--bind $common $common " "the mount point on the gitdir, which stops a rename of it"

# The board flag swaps the device mount and nothing else.
invocation=$(print_invocation 1)
layout=board
has "--dev-bind /dev /dev --ro-bind /sys /sys " "the host devices"
has "--size 524288 --tmpfs /dev/shm " "the tmpfs that takes /dev/shm back"

# A name the operator stage makes is missing: the launch must stop.
layout=missing-name
rm "$common/config.worktree"
if print_invocation 0 > /dev/null 2>&1; then
  fail "the sandbox program accepted a gitdir without config.worktree"
fi

# A submodule: its gitdir sits under the superproject's, and core.hooksPath
# sends git to a directory inside the checkout.
git init --quiet "$work/dep"
commit "$work/dep" first
git init --quiet "$work/super"
git -C "$work/super" submodule --quiet add "$work/dep" dep
commit "$work/super" first
git -C "$work/super" config core.hooksPath .githooks
check_layout submodule "$work/super"
read_only "$work/super/.githooks"
read_only "$common/modules/dep/config"
# Each directory between a protected path and the checkout bind is a
# mount point, so the session cannot rename it aside.
has "--bind $common $common " "the mount point on the gitdir"
has "--bind $common/modules $common/modules " "the mount point above the submodule gitdir"
has "--bind $common/modules/dep $common/modules/dep " "the mount point on the submodule gitdir"
has "--bind $work/super/dep $work/super/dep " "the mount point on the submodule checkout"

# A bare repository with worktrees: the common dir is outside the
# checkout, and the other worktree's admin dir must be read-only.
git clone --quiet --bare "$work/plain" "$work/tree/.bare"
git -C "$work/tree/.bare" worktree add --quiet "$work/tree/main" main
git -C "$work/tree/.bare" worktree add --quiet -b other "$work/tree/other"
check_layout worktree "$work/tree/main"
has "--bind $common $common " "the bind of the common dir outside the checkout"
has "--ro-bind $common/worktrees $common/worktrees " \
  "the read-only bind over the admin dirs of the worktrees"
has "--bind $own $own " "the admin dir of this worktree, bound back"
otherBind="--bind $work/tree/other $work/tree/other "
otherOwn="$common/worktrees/other"
if [ "$allWorktrees" -eq 1 ]; then
  # The other working tree is in the session, with the same protection
  # as the checkout. Its bind comes before every git bind, because a
  # later bind of a directory covers the binds made inside it.
  has "$otherBind" "the other working tree"
  [[ "${invocation%%"$otherBind"*}" != *"--ro-bind $common"* ]] \
    || fail "the bind of the other working tree comes after a read-only git bind"
  has "--bind $otherOwn $otherOwn " "the admin dir of the other worktree, bound back"
  read_only "$otherOwn/commondir"
  read_only "$otherOwn/gitdir"
  read_only "$otherOwn/config.worktree"
  read_only "$work/tree/other/.git"
  has "--setenv SANDBOX_ALL_WORKTREES 1 " "the word to the escape battery"
else
  hasnt "$otherBind" "a bind of another working tree"
  hasnt "--bind $otherOwn " "a writable bind of another worktree's admin dir"
fi
[ "$(git -C "$work/tree/main" rev-parse --is-inside-work-tree)" = true ] \
  || fail "git no longer reads the worktree after the operator stage"
[ "$(git -C "$work/tree/.bare" rev-parse --is-bare-repository)" = true ] \
  || fail "the common dir is no longer bare after the operator stage"

if [ "$failures" -gt 0 ]; then
  echo "$failures assertion(s) failed." >&2
  exit 1
fi
echo "the bwrap invocation holds for the plain, submodule and worktree layouts"
