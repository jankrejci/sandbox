# shellcheck shell=bash
# Run the gitlint rules against the test messages.
#
# Usage: run.sh <gitlint-dir> <tests-dir>
#
# Every message in pass/ must lint clean. Every message in fail/ must
# raise the rule its file name starts with, so `UT1-no-prefix.txt` must
# raise UT1. Every custom rule must have a failing message: a rule that
# stops firing then fails here and not in some later review.
set -euo pipefail

# shellcheck source=doctrine/tests/expect.sh
source "$(dirname "${BASH_SOURCE[0]}")/../expect.sh"

# shellcheck disable=SC2329  # called through expect
lint() {
  gitlint --config .gitlint --extra-path .gitlint-rules --msg-filename "$1"
}

# test_passing <tests-dir>
test_passing() {
  local message
  for message in "$1"/pass/*.txt; do
    expect pass "" lint "${message}"
  done
}

# test_failing <tests-dir>
test_failing() {
  local message name
  for message in "$1"/fail/*.txt; do
    name="$(basename "${message}")"
    expect fail ": ${name%%-*} " lint "${message}"
  done
}

# test_every_rule_has_a_message <tests-dir>
test_every_rule_has_a_message() {
  local rule
  while read -r rule; do
    expect pass "${rule}-" find "$1/fail" -name "${rule}-*.txt"
  done < <(sed -n 's/^ *id = "\(.*\)"$/\1/p' .gitlint-rules/*.py)
}

main() {
  local gitlint_dir="$1" tests_dir="$2"
  # The rules and the list of their ids are read from here.
  cd "${gitlint_dir}"
  test_passing "${tests_dir}"
  test_failing "${tests_dir}"
  test_every_rule_has_a_message "${tests_dir}"
  exit "${failures}"
}

main "$@"
