# Makes every git admin directory of the checkout bindable. It runs as
# the operator, before any session starts.
#
# Each admin directory holds the names that send git to a config and
# hooks: `config`, `config.worktree`, `hooks` and `commondir`. The
# sandbox binds each read-only, and bwrap cannot bind a name that does
# not exist. A name left free is one the session could make, and the
# operator's next git command would then read a config the session
# wrote. So every name exists before the session does, and the operator
# owns it.

# Arguments: the top of the checkout.
# Sets: common, own, trees, owns, adminDirs. `trees` holds the top of
# each working tree the session works in and `owns` the admin dir of
# each, the checkout first.
prepare_git_dirs() {
  local top=$1 dir key value tree hooks
  common=$(git -C "$top" rev-parse --path-format=absolute --git-common-dir)
  own=$(git -C "$top" rev-parse --path-format=absolute --git-dir)
  trees=()
  owns=()
  while IFS= read -r -d '' tree; do
    trees+=("$tree")
    owns+=("$(git -C "$tree" rev-parse --path-format=absolute --git-dir)")
  done < <(session_trees "$top")
  mapfile -d '' adminDirs < <(git_admin_dirs "$common" "${owns[@]}")
  for dir in "${adminDirs[@]}"; do
    if [ -f "$dir/config" ]; then
      # git takes hooks from this directory whether or not a template
      # made it.
      mkdir -p "$dir/hooks"
      # A commondir makes git ignore core.bare and core.worktree in the
      # config beside it. Per-worktree config is git's own place for
      # those two keys, so they move there. `git submodule` writes
      # core.worktree back, so they move again at every start.
      for key in core.bare core.worktree; do
        value=$(git config --file "$dir/config" "$key") || continue
        git config --file "$dir/config.worktree" "$key" "$value"
        git config --file "$dir/config" --unset "$key"
      done
      if [ "$(git config --file "$dir/config" extensions.worktreeConfig)" != true ]; then
        git config --file "$dir/config" core.repositoryformatversion 1
        git config --file "$dir/config" extensions.worktreeConfig true
      fi
      # `./` and not `.`, because libgit2 cannot open a repository whose
      # commondir reads `.`, and nix opens a flake through libgit2.
      if [ ! -e "$dir/commondir" ] || [ "$(cat "$dir/commondir")" = . ]; then
        printf './\n' > "$dir/commondir"
      fi
    fi
    [ -e "$dir/config.worktree" ] || : > "$dir/config.worktree"
  done
  # core.hooksPath can name a hooks directory inside a working tree,
  # which the session writes. It is made here too, so the sandbox can
  # bind it.
  for top in "${trees[@]}"; do
    while IFS= read -r -d '' tree; do
      hooks=$(git -C "$tree" rev-parse --path-format=absolute --git-path hooks)
      case "$hooks" in
        "$top"/* | "$common"/*) mkdir -p "$hooks" ;;
      esac
    done < <(git_worktrees "$top")
  done
}

# Clones each submodule the checkout has left uninitialised, so that its
# gitdir is the operator's and exists when the sandbox binds it. A
# gitdir the session made would belong to the sandbox user and carry a
# config nobody protected.
#
# The update runs without --init, so it clones only from a URL that is
# already in the operator's config. A session can write .gitmodules, and
# --init would copy a URL from it and clone with the operator's
# credentials. The onboarding asks before it initialises one.
# Arguments: the top of the checkout.
clone_submodules() {
  local top=$1 state path
  while read -r state path _; do
    case "$state" in
      -*) ;;
      *) continue ;;
    esac
    git -C "$top" submodule update -- "$path"
    case "$(git -C "$top" submodule status -- "$path")" in
      -*) die "the submodule $path is not initialised, and a session must not clone it. Examine its URL in .gitmodules, run 'git submodule update --init -- $path', then start again." ;;
    esac
  done < <(git -C "$top" submodule status)
}

# Gives the branch checked out in each working tree an upstream of the
# same name on origin, unless it has one. The session cannot write the
# git config, so without this a bare `git push` on a new branch fails
# until the operator records the upstream by hand.
# Arguments: the top of the checkout.
set_branch_upstreams() {
  local top=$1 tree branch
  while IFS= read -r -d '' tree; do
    branch=$(git -C "$tree" branch --show-current)
    [ -n "$branch" ] || continue
    git -C "$tree" config "branch.$branch.remote" > /dev/null && continue
    git -C "$tree" remote get-url origin > /dev/null 2>&1 || continue
    git -C "$tree" config "branch.$branch.remote" origin
    git -C "$tree" config "branch.$branch.merge" "refs/heads/$branch"
  done < <(git_worktrees "$top")
}
