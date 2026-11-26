# The access the sandbox user gets to the operator's home. It runs as
# the operator in the onboarding, when the flake names another user.
#
# The secrets and the state stay in the operator's home, owned by the
# operator, and the sandbox user reaches them through its group. A chmod
# on the home clears the ACL mask and a new token is made mode 600, and
# either would stop the next session, so the access is repaired on every
# start instead of checked. Each function changes only the entries that
# are wrong, because the trees can be large.
#
# Every walk skips a directory another user owns, with all below it: the
# sandbox user makes its own directories under the data directory, and
# the operator neither can enter them nor needs to.
#
# The sandbox user can write in these trees, so it can swap an entry for
# a symlink between find's test and the command find runs. The group
# change does not follow a symlink. The mode change does, but it only
# changes the bits of the file's own group, which the sandbox user is
# not in.
skipForeign=(-type d ! -user "$UID" -prune -o)

# Arguments: the group, the path.
grant_failed() {
  die "the launcher cannot give the group $1 access to $2, so the sandbox user cannot use it. Make sure that $(id -un) is in $1 and owns $2."
}

# Lets the group pass through each directory without listing it. Setting
# the entry also restores the ACL mask.
# Arguments: the group, the directories.
grant_traverse() {
  local group=$1 dir
  shift
  for dir in "$@"; do
    setfacl -m "g:$group:x" "$dir" || grant_failed "$group" "$dir"
  done
}

# Gives each tree to the group read-only, so an escape cannot plant a
# token, a key or a setting for the next session.
# Arguments: the group, the trees. A tree that does not exist is skipped.
grant_read() {
  local group=$1 tree
  shift
  for tree in "$@"; do
    [ -e "$tree" ] || continue
    find "$tree" "${skipForeign[@]}" -user "$UID" ! -type l ! -group "$group" \
      -exec chgrp -h "$group" {} + \
      || grant_failed "$group" "$tree"
    find "$tree" "${skipForeign[@]}" -user "$UID" ! -type l \
      \( ! -perm -g=r -o -perm /g=w -o -type d \( ! -perm -g=x -o -perm -1000 \) \) \
      -exec chmod g+rX,g-w,-t {} + \
      || grant_failed "$group" "$tree"
  done
}

# Gives a tree to the group read-write, with setgid on its directories
# so a new file keeps the group. The excluded paths are left to
# grant_read, so they are never group-writable, not even between the
# two calls.
# Arguments: the group, the tree, the excluded paths.
grant_write() {
  local group=$1 tree=$2 path
  local skip=()
  shift 2
  for path in "$@"; do
    skip+=(-path "$path" -prune -o)
  done
  find "$tree" "${skipForeign[@]}" "${skip[@]}" -user "$UID" ! -type l ! -group "$group" \
    -exec chgrp -h "$group" {} + \
    || grant_failed "$group" "$tree"
  find "$tree" "${skipForeign[@]}" "${skip[@]}" -user "$UID" ! -type l \
    \( ! -perm -g=rw -o -type d ! -perm -g=x \) \
    -exec chmod g+rwX {} + \
    || grant_failed "$group" "$tree"
  find "$tree" "${skipForeign[@]}" "${skip[@]}" -user "$UID" -type d ! -perm -g=s \
    -exec chmod g+s {} + \
    || grant_failed "$group" "$tree"
}

# Splits each git admin directory by ACL into what git writes during a
# session, which the group may write, and what runs as the operator, the
# config, the hooks and the pointers, which it may only read.
#
# A default ACL carries the split to every file the operator's git makes
# later, whatever its umask, and names the operator, so a file the
# session's git makes there stays writable by the operator's git. The
# sandbox binds the read-only half, and a host git command that rewrites
# one renames a new file over the bind. rebind.py binds it again only if
# the session cannot write it, which this split is what guarantees.
#
# A parent is split before the admin dirs inside it, so the read-only
# half of a submodule's gitdir is set last. Only the owner can set an
# ACL, so a protected path that belongs to anyone else stops the launch:
# the operator's git would run what that user wrote.
# Arguments: the group, the common dir, the admin dirs, sorted.
split_git_acl() {
  local group=$1 common=$2 dir path foreign
  local me=$UID
  local writable
  shift 2
  for dir in "$@"; do
    foreign=$(
      find "$dir" -mindepth 1 -maxdepth 1 ! -user "$me" \
        \( -name config -o -name config.worktree -o -name hooks -o -name commondir -o -name gitdir \)
      [ ! -d "$dir/hooks" ] || find "$dir/hooks" -mindepth 1 ! -user "$me"
    )
    [ -z "$foreign" ] \
      || die "$(id -un) does not own $foreign, so the operator's git would run what another user wrote there. Examine it and make it again as $(id -un)."
    setfacl -m "g:$group:rwx" -d -m "g::r-X,g:$group:r-X,u:$me:rwX" "$dir" \
      || die "the launcher cannot set an ACL on $dir, so the session could write the git config the operator runs."
    writable=(find "$dir" -mindepth 1
      \( -path "$dir/config" -o -path "$dir/config.worktree" -o -path "$dir/hooks"
      -o -path "$dir/commondir" -o -path "$dir/gitdir" -o -path "$dir/worktrees" \) -prune
      -o -user "$me")
    "${writable[@]}" -exec setfacl -m "g:$group:rwX" {} +
    "${writable[@]}" -type d -exec setfacl -d -m "g:$group:rwX" {} +
    for path in "$dir/config" "$dir/config.worktree" "$dir/commondir" "$dir/gitdir"; do
      [ ! -e "$path" ] || setfacl -m "g::r,g:$group:r" "$path"
    done
    # A submodule's own worktrees hold pointers the sandbox binds
    # read-only, and the pass over the parent made them writable.
    if [ "$dir" != "$common" ] && [ -d "$dir/worktrees" ]; then
      find "$dir/worktrees" -mindepth 1 -user "$me" -type d \
        -exec setfacl -m "g::r-X,g:$group:r-X" -d -m "g::r-X,g:$group:r-X" {} +
      find "$dir/worktrees" -mindepth 2 -maxdepth 2 -user "$me" \
        \( -name commondir -o -name gitdir -o -name config.worktree \) \
        -exec setfacl -m "g::r,g:$group:r" {} +
    fi
    if [ -d "$dir/hooks" ]; then
      find "$dir/hooks" -user "$me" -exec setfacl -m "g::r-X,g:$group:r-X" {} +
      find "$dir/hooks" -user "$me" -type d -exec setfacl -d -m "g::r-X,g:$group:r-X" {} +
    fi
  done
}
