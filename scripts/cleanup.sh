# The cleanup: the reverse of the onboarding, for a start from nothing.
# It removes what the onboarding and the sessions made under the home,
# and takes the access of the sandbox group from this checkout. It asks
# first, because the tokens, the login and the transcripts of every
# checkout go with it.
#
# lib/default.nix prepends this before setup.sh, which calls `cleanup`.

# Removes a tree. The sandbox user made part of the state, in
# directories the operator cannot always enter, so that user removes its
# own files first.
# Arguments: the sandbox user or nothing, the tree.
remove_tree() {
  local user=$1 tree=$2
  [ -e "$tree" ] || return 0
  if [ -n "$user" ]; then
    sudo -n -u "$user" -- /usr/bin/env "$(command -v rm)" -rf -- "$tree" 2> /dev/null || true
  fi
  rm -rf -- "$tree" || die "the cleanup cannot remove $tree. Remove it as root, then run the cleanup again."
}

cleanup() {
  local top common user='' group='' own overlay key value lock answer foreign
  local trees=(
    "$HOME/$configDir"
    "$HOME/$writeConfigDir"
    "$HOME/$dataDir"
    "$HOME/$cacheDir"
    "$HOME/$bridgeRootDir"
  )
  if [ ! -t 0 ] || [ ! -t 1 ]; then
    die "The cleanup asks before it removes anything, and there is no terminal."
  fi
  top=$(checkout_top)
  common=$(git -C "$top" rev-parse --path-format=absolute --git-common-dir)
  own=$(id -gn)

  if [ -e "$HOME/$overlayFile" ]; then
    overlay=$(python3 "$overlayReader" "$HOME/$overlayFile" "$tmpMaxMb" "$shmMaxMb")
    while IFS='=' read -r key value; do
      [ "$key" = user ] && user=$value
    done <<< "$overlay"
  fi
  # A user that is the operator under another name needs no switch and
  # got no access of its own.
  if [ -n "$user" ] && [ "$(id -u)" = "$(id -u "$user" 2> /dev/null || id -u)" ]; then
    user=
  fi
  if [ -n "$user" ]; then
    group=$(id -gn "$user")
  fi

  # A session holds the lock of its checkout for as long as it runs.
  for lock in "$HOME/$dataDir"/profiles/*/lock; do
    [ -e "$lock" ] || continue
    flock -n "$lock" true \
      || die "A session is running: ${lock%/lock}. Stop every session of the $name sandbox, then run the cleanup again."
  done

  echo "The cleanup of the $name sandbox removes:"
  echo "  ~/$configDir  (the overlay and the tokens)"
  echo "  ~/$writeConfigDir  (the write tokens)"
  echo "  ~/$dataDir  (the login of each agent, and the private home of every checkout with its transcripts and memory)"
  echo "  ~/$cacheDir and ~/$bridgeRootDir  (the shared caches and the files from the operator)"
  if [ -n "$group" ] && [ "$group" != "$own" ]; then
    echo "  the access of the group $group to $top"
    echo "  every access list in $common"
  fi
  echo "It keeps:"
  echo "  the files in the checkout, the commits and the branches"
  echo "  the names the onboarding made in the git directories, and the upstream of each branch"
  if [ -n "$group" ]; then
    echo "  the user $user, its group, the sudo rule, and the entry that lets $group pass through $HOME"
    echo "  the access of $group to any other checkout"
  fi
  echo
  read -r -p "Remove all of this? Type the word $name to confirm, or press Enter to cancel: " answer < /dev/tty
  [ "$answer" = "$name" ] || die "Nothing was removed."

  for tree in "${trees[@]}"; do
    remove_tree "$user" "$tree"
  done
  echo "  made the state of the $name sandbox under $HOME is removed"

  if [ -z "$group" ] || [ "$group" = "$own" ]; then
    return 0
  fi
  find "$top" -user "$UID" ! -type l -group "$group" -exec chgrp -h "$own" {} +
  find "$top" -user "$UID" -type d -perm -g=s -exec chmod g-s {} +
  # The onboarding made the tree group-writable. With a umask that keeps
  # the group from writing, that was not the state before it.
  if (($(umask) & 8#020)); then
    find "$top" -user "$UID" ! -type l -perm /g=w -exec chmod g-w {} +
  fi
  find "$common" -user "$UID" ! -type l -exec setfacl -b {} +
  echo "  made the group $group has no access to $top"
  foreign=$(find "$top" "$common" ! -user "$UID" -print -quit)
  if [ -n "$foreign" ]; then
    echo "  todo some files belong to another user, such as $foreign. A session made them. They stay as they are."
  fi
}
