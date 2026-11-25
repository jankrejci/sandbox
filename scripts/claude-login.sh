# Asks for the long-lived Claude token on the first onboarding, and
# again when it is old. The onboarding runs it as the operator, so the
# token file is the operator's and the session only reads it.
#
# The operator makes the token in a terminal of their own and pastes it
# here. The sign-in of Claude Code takes over its terminal and has no
# flag that writes the token to a file, so it does not run inside the
# onboarding, where it could hold the onboarding with it. With no
# token, any old one stays in place and the session falls back to
# /login.
#
# lib/agents.nix prepends tokenFile, renewDays and claudeBin.

file="$HOME/$tokenFile"
if [ -s "$file" ] \
  && [ $(($(date +%s) - $(stat -c %Y "$file"))) -lt $((renewDays * 86400)) ]; then
  exit 0
fi
if [ ! -t 0 ] || [ ! -t 1 ]; then
  echo "  todo there is no terminal, so the onboarding cannot ask for the Claude token. Use /login in the session."
  exit 0
fi

echo "The agent needs a Claude token of its own. To make one:"
echo "  1. Open a second terminal and run: $claudeBin setup-token"
echo "  2. Sign in there, and copy the token that starts with sk-ant-oat01-."
read -r -s -p "Paste the Claude token here, or press Enter to skip: " token < /dev/tty
echo
# A copy from a screen can carry spaces and a line break.
token=${token//[[:space:]]/}
if [ -z "$token" ]; then
  echo "  todo there is no Claude token, so the session uses /login. The next onboarding asks again."
  exit 0
fi
if [[ ! "$token" =~ ^sk-ant-oat01-[A-Za-z0-9_-]+$ ]]; then
  echo "  todo the text is not a Claude token, which starts with sk-ant-oat01-. The session uses /login. The next onboarding asks again."
  exit 0
fi

# Written beside its final name, so the move is a rename on one
# filesystem. The onboarding gives it to the sandbox group afterwards.
next="$file.$$"
trap 'rm -f "$next"' EXIT
(umask 077 && printf '%s\n' "$token" > "$next")
mv "$next" "$file"
echo "  made ~/$tokenFile"
