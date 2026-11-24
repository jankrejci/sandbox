# shellcheck shell=bash
# Fail when `CLAUDE.md` grows past a line limit.
#
# Usage: claude_md_limit.sh <root> <max-lines>
#
# The file is loaded into every session, so each line costs context in
# all of them. Past the limit, move detail into a rule or a skill that
# loads only when it applies.
set -euo pipefail

main() {
  local root="$1" max_lines="$2"
  local file="${root}/CLAUDE.md"
  if [[ ! -f "${file}" ]]; then
    echo "claude-md-limit: no CLAUDE.md"
    return
  fi

  local lines
  lines="$(wc -l <"${file}")"
  if (( lines > max_lines )); then
    echo "claude-md-limit: CLAUDE.md has ${lines} lines," \
      "the limit is ${max_lines}" >&2
    return 1
  fi
  echo "claude-md-limit: CLAUDE.md has ${lines} lines of ${max_lines}"
}

main "$@"
