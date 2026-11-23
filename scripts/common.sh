# Shared by the launcher, the session and the sandbox programs. Each is
# built by lib/ with this fragment first, so a fact two of them need has
# one spelling.

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

# git that accepts a repository another user owns. The checkout stays
# the operator's while the session and the sandbox run as the sandbox
# user, and git refuses such a repository without this.
sgit() {
  git -c safe.directory='*' "$@"
}

# Prints the top of the checkout the caller stands in, the superproject
# when the caller stands inside a submodule.
checkout_top() {
  local top
  top=$(sgit rev-parse --show-superproject-working-tree)
  printf '%s\n' "${top:-$(sgit rev-parse --show-toplevel)}"
}

# Prints every git admin directory the checkout uses, NUL-separated and
# sorted: the common dir, this worktree's own admin dir, and each
# directory under them that holds a HEAD beside a config or a commondir,
# which is a submodule's gitdir or one of its worktrees. The admin dirs
# of the other worktrees are left out, because the sandbox binds them
# read-only whole.
#
# The operator stage makes each of these bindable and the sandbox binds
# what it finds, so both call this one search and cannot disagree.
# Arguments: the common dir, this worktree's admin dir.
git_admin_dirs() {
  local common=$1 own=$2 head dir
  local starts=("$common")
  [ "$own" = "$common" ] || starts+=("$own")
  find "${starts[@]}" -path "$common/worktrees" -prune -o -type f -name HEAD -print0 \
    | while IFS= read -r -d '' head; do
      dir=${head%/HEAD}
      [ -f "$dir/config" ] || [ -f "$dir/commondir" ] || continue
      printf '%s\0' "$dir"
    done | sort -zu
}

# Prints every working tree of the checkout, NUL-separated: the top and
# each initialised submodule, at any depth.
# Arguments: the top of the checkout.
git_worktrees() {
  printf '%s\0' "$1"
  # shellcheck disable=SC2016
  sgit -C "$1" submodule --quiet foreach --recursive 'printf "%s\0" "$PWD"'
}
