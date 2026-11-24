# The onboarding: everything that must be made or repaired on the host
# by the owner of the home before a session starts in this checkout. It
# is an app of its own, and the launcher of an agent runs it first
# unless the agent must leave the host as it is.
#
# Arguments: --write to ask for the write tokens too, or --cleanup to
# remove what the onboarding and the sessions made, as cleanup.sh says.
#
# lib/default.nix prepends the values this reads, one shell variable
# each, then common.sh, gitdirs.sh and grants.sh. `agentTable` holds one
# line per agent, the fields separated by tabs: the state directory
# under the home, the login program or `-`, and the read-only paths.

[ -O "$HOME" ] \
  || die "$(id -un) does not own $HOME. Start the sandbox as the owner of the home; the launcher switches to the sandbox user itself."

write=0
case "${1:-}" in
  --write) write=1 ;;
  --cleanup)
    cleanup
    exit 0
    ;;
  "") ;;
  *) die "Usage: ${0##*/} [--write | --cleanup]" ;;
esac
if [ "$write" -eq 1 ] && [ -z "$writeCredentials" ]; then
  die "--write needs a credential with write = true, and this sandbox declares none."
fi

# The config directory holds the secrets and the overlay. It is private
# to the operator until the grant below opens it to the sandbox group.
(umask 077 && mkdir -p "$HOME/$configDir")

# A missing overlay is written as a commented template, so the user and
# the limits are filled in in place. Once it names a user, the session
# program reads it as that user, so it is written group-readable and
# given the group of the config directory, beside its final name so the
# move keeps that group.
if [ ! -e "$HOME/$overlayFile" ]; then
  next="$HOME/$overlayFile.$$"
  (
    umask 027
    cat > "$next" << TEMPLATE
# The overlay of the sandbox $name. It can lower a limit and name the user,
# and nothing else.
#
# user = "$defaultUser"         # run the sandbox as this user
#
# [limits]
# tmp_size_mb = $tmpMaxMb
# shm_size_mb = $shmMaxMb
TEMPLATE
  )
  group=$(stat -c %G "$HOME/$configDir")
  chgrp "$group" "$next" 2> /dev/null || true
  mv "$next" "$HOME/$overlayFile"
fi

# The questions come before the overlay is read, because they can write
# the user into it. The write tokens are asked for only with the flag.
"$onboard" setup
if [ "$write" -eq 1 ]; then
  "$onboard" write-tokens
fi

overlay=$(python3 "$overlayReader" "$HOME/$overlayFile" "$tmpMaxMb" "$shmMaxMb")
sandboxUser=
while IFS='=' read -r key value; do
  [ "$key" = user ] && sandboxUser=$value
done <<< "$overlay"
# The test is on the uid and not the name, because a second passwd entry
# sharing the uid answers to a name `id -un` never prints.
switchUser=0
if [ -n "$sandboxUser" ] && [ "$(id -u)" != "$(id -u "$sandboxUser" 2> /dev/null || true)" ]; then
  switchUser=1
fi

# What every checkout's next session reads from the state of an agent.
readOnly=()
# The table is read on a descriptor of its own, so a login keeps the
# terminal as its input.
while IFS=$'\t' read -r -u 3 agentStateDir agentLogin agentReadOnlyPaths; do
  # The agent's login is made by the operator, so the file is the
  # operator's and the sandbox user can read it and cannot replace it.
  if [ "$agentLogin" != - ]; then
    "$agentLogin"
  fi

  # A missing setting of the agent is seeded: a name with an extension
  # as a file, empty JSON for a .json one, the rest as directories. The
  # session only reads these, so umask 027 seeds them group-read and not
  # group-writable, and an escape that is the sandbox user can neither
  # write one nor feed the next session. A symlink is left alone,
  # dangling or not, so bwrap names it when the bind fails.
  #
  # The state directory is group-writable, and write access to a
  # directory is enough to remove or rename a file in it, so it gets the
  # sticky bit: only the owner of a file can then replace it.
  (umask 007 && mkdir -p "$HOME/$agentStateDir")
  [ -O "$HOME/$agentStateDir" ] \
    || die "$(id -un) does not own ~/$agentStateDir, so the onboarding cannot protect the agent settings in it. Make it again as $(id -un)."
  chmod +t "$HOME/$agentStateDir"
  for f in $agentReadOnlyPaths; do
    path="$HOME/$agentStateDir/$f"
    readOnly+=("$path")
    if [ -e "$path" ] || [ -L "$path" ]; then
      continue
    fi
    (
      umask 027
      case "$f" in
        *.json) echo '{}' > "$path" ;;
        *.*) touch "$path" ;;
        *) mkdir "$path" ;;
      esac
    )
  done
done 3< "$agentTable"

top=$(checkout_top)
clone_submodules "$top"
prepare_git_dirs "$top"
set_branch_upstreams "$top"

if [ "$switchUser" -eq 1 ]; then
  group=$(id -gn "$sandboxUser")

  mkdir -p "$HOME/.local/share" "$HOME/$dataDir" "$HOME/$cacheDir" "$HOME/$bridgeRootDir"
  grant_traverse "$group" "$HOME" "$HOME/.config" "$HOME/.local" "$HOME/.local/share" "$HOME/.cache"
  for d in "$dataDir" "$cacheDir" "$bridgeRootDir"; do
    grant_write "$group" "$HOME/$d" "${readOnly[@]}"
  done
  grant_read "$group" "$HOME/$configDir" "$HOME/$writeConfigDir" "${readOnly[@]}" "$HOME/.gitconfig"
  # The nix proxy socket in the bridge directory has mode 0666, so no
  # other local user may pass through to it.
  find "$HOME/$bridgeRootDir" -maxdepth 0 -perm /o=rwx -exec chmod o-rwx {} + \
    || grant_failed "$group" "$HOME/$bridgeRootDir"

  # The admin dirs that carry a config, and this worktree's own.
  gitDirs=()
  for d in "${adminDirs[@]}"; do
    if [ -f "$d/config" ] || [ "$d" = "$own" ]; then
      gitDirs+=("$d")
    fi
  done
  split_git_acl "$group" "$common" "${gitDirs[@]}"

  # The session edits the working tree, so the group writes it. The .git
  # files keep their mode, because each points the operator's git at a
  # gitdir and the sandbox binds them read-only.
  skip=()
  while IFS= read -r -d '' tree; do
    skip+=("$tree/.git")
  done < <(git_worktrees "$top")
  grant_write "$group" "$top" "${skip[@]}"
  echo "  ok   the group $group can write $top"
fi

# After the split above, because the fetch runs the operator's git in
# the checkout, and the split refuses a config another user wrote.
"$onboard" checkout "$top"
