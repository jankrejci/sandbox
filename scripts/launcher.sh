# The operator stage of the sandbox: everything that must be made or
# repaired by the owner of the home before a session starts. It ends by
# handing over to the session program, as the sandbox user when the
# overlay names one.
#
# lib/default.nix prepends the values this reads, one shell variable
# each, then common.sh, gitdirs.sh and grants.sh.

[ -O "$HOME" ] \
  || die "$(id -un) does not own $HOME. Start the sandbox as the owner of the home; the launcher switches to the sandbox user itself."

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
# The $name sandbox overlay. It can lower a limit and name the user,
# and nothing else.
#
# user = "$defaultUser"         # run the sandbox as this user; omit to run as the caller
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

# The flags are read here only to decide what the onboarding asks for.
# The whole command line goes on to the session program, which reads
# them again.
parse_flags "$@"
if [ "$write" -eq 1 ] && [ -z "$writeCredentials" ]; then
  die "--write needs a credential with write = true, and this sandbox declares none."
fi

# The onboarding runs before the overlay is read, because it can write
# the user into it. A write launch also asks for the write tokens, so a
# launch without the flag never asks for them.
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

# The agent's login is made while the launcher is still the operator, so
# the file is the operator's and the sandbox user can read it and cannot
# replace it.
if [ -n "$agentLogin" ]; then
  "$agentLogin"
fi

# A missing setting of the agent is seeded: a name with an extension as
# a file, empty JSON for a .json one, the rest as directories. The
# session only reads these, so umask 027 seeds them group-read and not
# group-writable, and an escape that is the sandbox user can neither
# write one nor feed the next session. A symlink is left alone, dangling
# or not, so bwrap names it when the bind fails.
#
# The state directory is group-writable, and write access to a directory
# is enough to remove or rename a file in it, so it gets the sticky bit:
# only the owner of a file can then replace it.
(umask 007 && mkdir -p "$HOME/$agentStateDir")
[ -O "$HOME/$agentStateDir" ] \
  || die "$(id -un) does not own ~/$agentStateDir, so the launcher cannot protect the agent settings in it. Make it again as $(id -un)."
chmod +t "$HOME/$agentStateDir"
for f in $agentReadOnlyPaths; do
  path="$HOME/$agentStateDir/$f"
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

top=$(checkout_top)
clone_submodules "$top"
prepare_git_dirs "$top"
set_branch_upstreams "$top"

if [ "$switchUser" -eq 1 ]; then
  group=$(id -gn "$sandboxUser")
  readOnly=()
  for f in $agentReadOnlyPaths; do
    readOnly+=("$HOME/$agentStateDir/$f")
  done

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

if [ "$switchUser" -eq 0 ]; then
  exec "$session" "$@"
fi

# HOME stays the operator's, so the sandbox user reads the secrets and
# writes the state there through its group and the uid is the only
# thing that changes. sudo clears TERM, which the session needs, and
# ZELLIJ and TMUX, which the sandbox passes on for the reason it gives.
# The rule the operator adds names /usr/bin/env, so that is what runs.
command -v sudo > /dev/null \
  || die "sudo is not on PATH, so the launcher cannot switch to $sandboxUser."
exec sudo -u "$sandboxUser" -- /usr/bin/env HOME="$HOME" TERM="${TERM:-dumb}" \
  ${ZELLIJ+ZELLIJ="$ZELLIJ"} ${TMUX+TMUX="$TMUX"} "$session" "$@"
