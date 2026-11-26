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

# Prints every git admin directory the session uses, NUL-separated and
# sorted: the common dir, the admin dir of each working tree it is
# given, and each directory under them that holds a HEAD beside a config
# or a commondir, which is a submodule's gitdir or one of its worktrees.
# The admin dirs of the working trees it is not given are left out,
# because the sandbox binds them read-only whole.
#
# The onboarding makes each of these bindable and the sandbox binds
# what it finds, so both call this one search and cannot disagree.
# Arguments: the common dir, the admin dir of each working tree.
git_admin_dirs() {
  local common=$1 own head dir
  local starts=("$common")
  shift
  for own in "$@"; do
    [ "$own" = "$common" ] || starts+=("$own")
  done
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

# Prints the top of each working tree the session works in,
# NUL-separated, the checkout first. With `allWorktrees` set to 1 by
# the program that includes this, the
# working trees that share the repository of the checkout follow it. A
# bare repository is no working tree, and a tree whose directory is gone
# is left out.
# Arguments: the top of the checkout.
session_trees() {
  local top=$1 item tree=
  printf '%s\0' "$top"
  [ "${allWorktrees:-0}" -eq 1 ] || return 0
  while IFS= read -r -d '' item; do
    case "$item" in
      "worktree "*) tree=${item#worktree } ;;
      bare) tree= ;;
      "")
        if [ -n "$tree" ] && [ "$tree" != "$top" ] && [ -d "$tree" ]; then
          printf '%s\0' "$tree"
        fi
        tree=
        ;;
    esac
  done < <(sgit -C "$top" worktree list --porcelain -z)
}
