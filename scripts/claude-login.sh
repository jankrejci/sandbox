# Makes the long-lived Claude token on the first launch, and again when
# it is old. The launcher runs it as the operator, so the token file is
# the operator's and the session only reads it.
#
# setup-token shows the token once on its screen and has no flag that
# writes it to a file, so the screen is logged and the token read back
# from the log. The pty is 1000 columns wide, so the token is on one
# line. The empty config dir keeps the flow away from the operator's own
# ~/.claude. A failed flow leaves any old token in place, and the
# session falls back to /login.
#
# lib/agents.nix prepends tokenFile, renewDays and claudeBin.

file="$HOME/$tokenFile"
if [ -s "$file" ] \
  && [ $(($(date +%s) - $(stat -c %Y "$file"))) -lt $((renewDays * 86400)) ]; then
  exit 0
fi
if [ ! -t 0 ] || [ ! -t 1 ]; then
  echo "  todo there is no terminal, so the onboarding cannot make the Claude token. Use /login in the session."
  exit 0
fi

work=$(umask 077 && mktemp -d)
next="$file.$$"
trap 'rm -rf "$work" "$next"' EXIT
echo "Sign in to make the agent's Claude token. The launcher keeps it in ~/$tokenFile."
CLAUDE_CONFIG_DIR="$work/config" SHELL="$BASH" \
  script -qefc "stty cols 1000 && exec $claudeBin setup-token" "$work/log" || true
token=$(grep -a -o -E 'sk-ant-oat01-[A-Za-z0-9_-]+' "$work/log" | tail -n 1 || true)
if [ -z "$token" ]; then
  echo "  todo the sign-in gave no token, so the session uses /login. The next launch tries again."
  exit 0
fi

# Written beside its final name, so the move is a rename on one
# filesystem. The launcher gives it to the sandbox group afterwards.
(umask 077 && printf '%s\n' "$token" > "$next")
mv "$next" "$file"
echo "  made ~/$tokenFile"
