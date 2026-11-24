# shellcheck shell=bash
# Run the instruction checks against fixtures, each way.
#
# Usage: run.sh <lib-dir> <fixtures-dir>
set -euo pipefail

# shellcheck source=doctrine/tests/expect.sh
source "$(dirname "${BASH_SOURCE[0]}")/../expect.sh"

test_paths() {
  local lib="$1" fixtures="$2"
  local -a paths=(python3 "${lib}/instruction_paths.py")
  expect pass "4 files, every path exists" \
    "${paths[@]}" "${fixtures}/paths-pass" 4
  expect fail "scanned 4 files, expected at least 5" \
    "${paths[@]}" "${fixtures}/paths-pass" 5
  expect fail "CLAUDE.md:3: \`docs/missing.md\` does not exist" \
    "${paths[@]}" "${fixtures}/paths-missing" 1
  expect fail "CLAUDE.md:4: \`./nowhere/file.md\` does not exist" \
    "${paths[@]}" "${fixtures}/paths-missing" 1
}

test_limit() {
  local lib="$1"
  local -a limit=(bash "${lib}/claude_md_limit.sh")
  local tree
  tree="$(mktemp -d)"
  expect pass "no CLAUDE.md" "${limit[@]}" "${tree}" 200
  seq 200 >"${tree}/CLAUDE.md"
  expect pass "200 lines of 200" "${limit[@]}" "${tree}" 200
  seq 201 >"${tree}/CLAUDE.md"
  expect fail "has 201 lines, the limit is 200" "${limit[@]}" "${tree}" 200
}

main() {
  local lib="$1" fixtures="$2"
  test_paths "${lib}" "${fixtures}"
  test_limit "${lib}"
  exit "${failures}"
}

main "$@"
