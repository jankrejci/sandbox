# The launcher of one agent, run by the operator. It makes the host
# ready through the onboarding, or only checks that it is ready, and
# hands over to the session program, as the sandbox user when the
# overlay names one.
#
# lib/default.nix prepends the values this reads, one shell variable
# each, then common.sh and flags.sh.

[ -O "$HOME" ] \
  || die "$(id -un) does not own $HOME. Start the sandbox as the owner of the home; the launcher switches to the sandbox user itself."

# The flags are read here only for the onboarding. The whole command
# line goes on to the session program, which reads them again.
parse_flags "$@"
if [ "$write" -eq 1 ] && [ -z "$writeCredentials" ]; then
  die "--write needs a credential with write = true, and this sandbox declares none."
fi

notReady="Run 'nix run .#onboarding' in this checkout first. This command leaves the host as it is."
if [ "$runOnboarding" -eq 1 ]; then
  if [ "$write" -eq 1 ]; then
    "$onboarding" --write
  else
    "$onboarding"
  fi
elif [ ! -e "$HOME/$overlayFile" ]; then
  die "The sandbox is not set up on this host: ~/$overlayFile is missing. $notReady"
fi

overlay=$(python3 "$overlayReader" "$HOME/$overlayFile" "$tmpMaxMb" "$shmMaxMb")
sandboxUser=
while IFS='=' read -r key value; do
  [ "$key" = user ] && sandboxUser=$value
done <<< "$overlay"
# The test is on the uid and not the name, because a second passwd entry
# sharing the uid answers to a name `id -un` never prints.
if [ -z "$sandboxUser" ] || [ "$(id -u)" = "$(id -u "$sandboxUser" 2> /dev/null || true)" ]; then
  exec "$session" "$@"
fi

command -v sudo > /dev/null \
  || die "sudo is not on PATH, so the launcher cannot switch to $sandboxUser."
# The grant on the checkout is the last thing the onboarding makes, so
# a sandbox user that can write the checkout has all of it.
if [ "$runOnboarding" -eq 0 ] \
  && ! sudo -n -u "$sandboxUser" -- /usr/bin/env test -w "$(checkout_top)"; then
  die "$sandboxUser cannot write this checkout, so the sandbox is not set up for it. $notReady"
fi

# HOME stays the operator's, so the sandbox user reads the secrets and
# writes the state there through its group and the uid is the only
# thing that changes. sudo clears TERM, which the session needs, and
# ZELLIJ and TMUX, which the sandbox passes on for the reason it gives.
# The rule the operator adds names /usr/bin/env, so that is what runs.
exec sudo -u "$sandboxUser" -- /usr/bin/env HOME="$HOME" TERM="${TERM:-dumb}" \
  ${ZELLIJ+ZELLIJ="$ZELLIJ"} ${TMUX+TMUX="$TMUX"} "$session" "$@"
