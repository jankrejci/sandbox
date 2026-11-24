# Makes the long-lived Claude token on the first launch, and again when
# it is old. The onboarding runs it as the operator, so the token file
# is the operator's and the session only reads it.
#
# setup-token shows the token once on its screen and has no flag that
# writes it to a file, so the screen is logged and the token read back
# from the log. The screen keeps the width of the terminal, so a narrow
# one breaks the token over lines, and read_token joins them. The empty
# config dir keeps the flow away from the operator's own ~/.claude. A
# failed flow leaves any old token in place, and the session falls back
# to /login.
#
# lib/agents.nix prepends tokenFile, renewDays and claudeBin.

# Prints the last token in a log of the screen, or nothing. A token has
# no space in it, so a line break inside one leaves it at the end of its
# line, and the lines after it that hold token characters alone are its
# rest.
# Arguments: the log.
read_token() {
  sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\r//g' "$1" | awk '
    { gsub(/^[^A-Za-z0-9_-]+|[^A-Za-z0-9_-]+$/, "") }
    open && /^[A-Za-z0-9_-]+$/ { token = token $0; next }
    { open = 0 }
    match($0, /sk-ant-oat01-[A-Za-z0-9_-]+/) {
      token = substr($0, RSTART, RLENGTH)
      open = (RSTART + RLENGTH - 1 == length($0))
    }
    END { print token }
  '
}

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
echo "Sign in to make the agent's Claude token. The onboarding keeps it in ~/$tokenFile."
echo "Press Ctrl-C to leave the sign-in. The session then uses /login."
CLAUDE_CONFIG_DIR="$work/config" SHELL="$BASH" \
  script -qefc "exec $claudeBin setup-token" "$work/log" || true
token=$(read_token "$work/log")
if [ -z "$token" ]; then
  echo "  todo the sign-in gave no token, so the session uses /login. The next onboarding tries again."
  exit 0
fi

# Written beside its final name, so the move is a rename on one
# filesystem. The onboarding gives it to the sandbox group afterwards.
(umask 077 && printf '%s\n' "$token" > "$next")
mv "$next" "$file"
echo "  made ~/$tokenFile"
