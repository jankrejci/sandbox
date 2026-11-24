# shellcheck shell=bash
# The assertion the shell tests share.
#
# Usage: source expect.sh
#
# A test calls `expect` for each case and ends with
# `exit "${failures}"`.

failures=0

# expect <pass|fail> <text> <command...>: run the command, and count a
# failure unless it ends as named and prints the text.
expect() {
  local want="$1" text="$2" output got="pass"
  shift 2
  output="$("$@" 2>&1)" || got="fail"
  if [[ "${got}" != "${want}" ]] \
    || ! grep -qF -- "${text}" <<<"${output}"; then
    echo "FAIL: $* gave ${got}, expected ${want} with '${text}':" >&2
    echo "${output}" >&2
    failures=$((failures + 1))
  fi
}
