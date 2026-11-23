# The onboarding of the sandbox. The launcher runs it as the operator on
# every start, before it switches user, so a missing user, token or key
# is found and explained before the session needs it. On a terminal it
# asks for what it can make itself and writes it; what needs root it
# explains. Each step prints one line, and the launcher waits for the
# operator to read them before the session draws over them.
#
# It reports where the checkout stands and moves nothing: no merge, no
# submodule update. The session works on the checkout as it is.
#
# lib/default.nix prepends the values this reads, then common.sh.

# Prints one line of the onboarding log.
# Arguments: the status (ok, made, todo or info), the message.
log() {
  printf '  %-4s %s\n' "$1" "$2"
}

# Asks the operator one question. Without a terminal it asks nothing and
# fails, so every question has a way to skip it.
# Arguments: the question. Outputs: the answer.
ask() {
  local answer
  ((interactive)) || return 1
  read -r -p "$1" answer < /dev/tty
  printf '%s\n' "$answer"
}

# Asks like ask, and does not show what the operator types.
ask_secret() {
  local answer
  ((interactive)) || return 1
  read -r -s -p "$1" answer < /dev/tty
  printf '\n' >&2
  printf '%s\n' "$answer"
}

# Writes a secret beside its final name and moves it into place, so a
# session never reads half a file. It is private to the operator; the
# launcher gives the sandbox group read access after this.
# Arguments: the file, the line.
write_secret() {
  local next="$1.$$"
  (umask 077 && mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" > "$next")
  mv "$next" "$1"
}

# Prints the user the overlay names, or nothing.
overlay_user() {
  python3 "$overlayReader" "$HOME/$overlayFile" "$tmpMaxMb" "$shmMaxMb" | sed -n 's/^user=//p'
}

# Writes the user into the overlay. The commented template line is
# replaced where it stands. An overlay without it gets the key at the
# top, because a top-level key must come before the first table.
set_overlay_user() {
  local file="$HOME/$overlayFile"
  local next="$file.$$"
  if grep -q '^# user = ' "$file"; then
    (umask 027 && sed "s/^# user = .*/user = \"$1\"/" "$file" > "$next")
  else
    (umask 027 && {
      printf 'user = "%s"\n' "$1"
      cat "$file"
    } > "$next")
  fi
  mv "$next" "$file"
}

# Finds the user the sandbox runs as, and asks for one when the overlay
# names none.
# Sets: sandboxUser.
choose_user() {
  local answer
  sandboxUser=$(overlay_user)
  if [ -n "$sandboxUser" ]; then
    log ok "the overlay runs the sandbox as $sandboxUser"
    return 0
  fi
  if ! answer=$(ask "Type the user to run the sandbox as, or - to run it as $(id -un) [$defaultUser]: "); then
    log todo "the sandbox runs as $(id -un). Set user in ~/$overlayFile to run it as an unprivileged user."
    return 0
  fi
  answer=${answer:-$defaultUser}
  if [ "$answer" = - ]; then
    log todo "the sandbox runs as $(id -un), as you asked."
    return 0
  fi
  [[ "$answer" =~ ^[a-z_][a-z0-9_-]*$ ]] \
    || die "$answer is not a user name. Start the launcher again and type a user name."
  set_overlay_user "$answer"
  sandboxUser=$answer
  log made "the overlay runs the sandbox as $sandboxUser"
}

# Makes sure that the operator can start the sandbox as its user: the
# user exists, the operator is in its group in this login, and sudo lets
# the operator run the session as that user. Each needs root, so this
# stops and says what to run.
check_user() {
  local group me
  me=$(id -un)
  [ -n "$sandboxUser" ] || return 0
  id -u "$sandboxUser" > /dev/null 2>&1 \
    || die "The user $sandboxUser does not exist. As root, run 'groupadd $sandboxUser' and 'useradd --no-create-home --shell /usr/sbin/nologin --gid $sandboxUser $sandboxUser'."
  [ "$(id -u "$sandboxUser")" != "$(id -u)" ] || return 0
  group=$(id -gn "$sandboxUser")
  [[ " $(id -nG) " == *" $group "* ]] \
    || die "This login of $me is not in the group $group. As root, run 'usermod -aG $group $me'. Then log in again."
  if ! command -v sudo > /dev/null \
    || ! sudo -n -u "$sandboxUser" /usr/bin/env true 2> /dev/null; then
    die "sudo does not let $me run /usr/bin/env as $sandboxUser without a password. As root, add the sudo rule '$me ALL=($sandboxUser) NOPASSWD: /usr/bin/env'."
  fi
  log ok "$sandboxUser exists, $me is in $group, and sudo lets $me switch to $sandboxUser"
  if [[ " $(id -nG "$sandboxUser") " =~ \ (wheel|sudo)\  ]]; then
    log todo "$sandboxUser is in wheel or sudo. An escape would reach the host as root. Remove it from the group."
  fi
}

# Makes sure that each declared credential has its token, and asks for
# the ones that do not. A token is one line in `<name>.txt`. The user
# name that goes with it, when there is one, is one line in
# `<name>.user`: written from the declaration, or asked for.
#
# A token is never replaced here. To change one, delete its file and
# start again.
# Arguments: the directory under the home, `all` or `write`.
ensure_credentials() {
  local dir="$HOME/$1/credentials" which=$2
  local cred user askUser write prompt help file secret
  while IFS=$'\t' read -r cred user askUser write prompt help; do
    [ -n "$cred" ] || continue
    [ "$which" = all ] || [ "$write" = 1 ] || continue
    [ "$which" = all ] || prompt="$prompt, with write access"
    file="$dir/$cred.txt"
    if [ "$user" != - ] && [ "$(cat "$dir/$cred.user" 2> /dev/null)" != "$user" ]; then
      write_secret "$dir/$cred.user" "$user"
    fi
    if [ -s "$file" ] && { [ "$askUser" = 0 ] || [ -s "$dir/$cred.user" ]; }; then
      log ok "$file"
      continue
    fi
    if ((interactive)) && [ "$help" != - ]; then
      printf '\n%s: %s\n' "$cred" "$help" >&2
    fi
    if [ "$askUser" = 1 ] && [ ! -s "$dir/$cred.user" ]; then
      if ! user=$(ask "Type the user name for $prompt, or press Enter to skip: ") || [ -z "$user" ]; then
        log todo "$file is missing, so the session cannot use $prompt."
        continue
      fi
      write_secret "$dir/$cred.user" "$user"
    fi
    if [ ! -s "$file" ]; then
      if ! secret=$(ask_secret "Paste $prompt, or press Enter to skip: ") || [ -z "$secret" ]; then
        log todo "$file is missing, so the session cannot use $prompt."
        continue
      fi
      write_secret "$file" "$secret"
    fi
    log made "$file"
  done < "$credentials"
}

# Makes sure that there is an ssh key when the sandbox declares a host,
# and offers to make one. It has no passphrase, because the session runs
# unattended.
ensure_ssh_key() {
  local dir="$HOME/$sshKeyDir" keyName answer
  [ -n "$sshKeyDir" ] || return 0
  keyName="$name-$(uname -n)"
  mkdir -p "$dir"
  if [ -n "$(find "$dir" -maxdepth 1 -type f ! -name '*.pub' -print -quit)" ]; then
    log ok "an ssh key in ~/$sshKeyDir"
    return 0
  fi
  if ! answer=$(ask "There is no ssh key for the sandbox. Make ~/$sshKeyDir/$keyName now? [y/N] ") \
    || [ "$answer" != y ]; then
    log todo "there is no key in ~/$sshKeyDir, so no ssh host answers."
    return 0
  fi
  ssh-keygen -q -t ed25519 -N "" -C "$keyName" -f "$dir/$keyName"
  log made "$dir/$keyName"
  log todo "authorise this key on each host: $(cut -d ' ' -f 1,2 "$dir/$keyName.pub")"
}

# Prints the name .gitmodules gives the submodule at a path.
# Arguments: the top of the checkout, the path.
submodule_name() {
  git -C "$1" config --file .gitmodules --get-regexp '^submodule\..*\.path$' \
    | awk -v path="$2" '$2 == path {
        sub(/^submodule\./, "", $1)
        sub(/\.path$/, "", $1)
        print $1
      }'
}

# Offers to initialise each submodule that has no URL in the operator's
# config. The URL comes from .gitmodules, which a session can write, so
# the operator sees it and agrees before git copies it into the config.
# The launcher then clones from the URL in the config.
init_submodules() {
  local top state path module url answer
  top=$(checkout_top)
  while read -r state path _; do
    [[ "$state" == -* ]] || continue
    module=$(submodule_name "$top" "$path")
    if git -C "$top" config --get "submodule.$module.url" > /dev/null; then
      continue
    fi
    url=$(git -C "$top" config --file .gitmodules "submodule.$module.url")
    if ! answer=$(ask "The submodule $path is not initialised. Clone it from $url? [y/N] ") \
      || [ "$answer" != y ]; then
      log todo "the submodule $path is not initialised. Examine its URL in .gitmodules, then run 'git submodule update --init -- $path'."
      continue
    fi
    git -C "$top" submodule --quiet init -- "$path"
    log made "the submodule $path clones from $url"
  done < <(git -C "$top" submodule status)
}

# Prints whether git can name the author of a commit in each working
# tree. A submodule keeps its own config, so an identity set for the
# checkout does not reach it.
check_git_identity() {
  local top tree
  top=$(checkout_top)
  while IFS= read -r -d '' tree; do
    if git -C "$tree" config user.name > /dev/null && git -C "$tree" config user.email > /dev/null; then
      log ok "git names the author in $tree"
    else
      log todo "git has no user.name or user.email in $tree, so a commit there fails."
    fi
  done < <(git_worktrees "$top")
}

# Prints where one working tree stands against its upstream.
# Arguments: the tree.
report_tree() {
  local branch upstream behind ahead status=info
  if ! branch=$(git -C "$1" symbolic-ref --quiet --short HEAD); then
    log info "$1 is detached at $(git -C "$1" rev-parse --short HEAD)"
    return 0
  fi
  if ! upstream=$(git -C "$1" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2> /dev/null); then
    log info "$1 is on $branch, which has no upstream yet"
    return 0
  fi
  read -r behind ahead < <(git -C "$1" rev-list --left-right --count "$upstream...HEAD")
  ((behind == 0)) || status=todo
  log "$status" "$1 is on $branch, $ahead ahead of and $behind behind $upstream"
}

# Fetches the upstream and prints where each working tree stands. An
# upstream that does not answer in time is reported and does not stop
# the start. ssh runs in batch mode, so it fails at once and does not
# ask for a passphrase.
# Arguments: the top of the checkout.
report_upstream() {
  local tree
  if GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes" \
    timeout "$fetchTimeoutSeconds" \
    git -C "$1" fetch --quiet --recurse-submodules=yes > /dev/null 2>&1; then
    log ok "fetched the upstream"
  else
    log info "the fetch failed or took more than $fetchTimeoutSeconds s, so the lines below are from the last fetch"
  fi
  while IFS= read -r -d '' tree; do
    report_tree "$tree"
  done < <(git_worktrees "$1")
}

interactive=0
if [ -t 0 ] && [ -t 1 ]; then
  interactive=1
fi
case "${1:-}" in
  setup)
    printf '=== %s onboarding ===\n' "$name"
    choose_user
    check_user
    ensure_credentials "$configDir" all
    ensure_ssh_key
    init_submodules
    check_git_identity
    ;;
  write-tokens)
    ensure_credentials "$writeConfigDir" write
    ;;
  checkout)
    report_upstream "${2:?the top of the checkout}"
    ;;
  *)
    die "Usage: ${0##*/} setup | write-tokens | checkout <top>"
    ;;
esac
