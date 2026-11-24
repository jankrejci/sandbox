# shellcheck shell=bash
# Run the gitlint app on a scratch repository, with each source of the
# review base.
#
# Usage: app.sh <app>
#
# The app was built with the review base `main`.
set -euo pipefail

# shellcheck source=doctrine/tests/expect.sh
source "$(dirname "${BASH_SOURCE[0]}")/../expect.sh"

export GIT_AUTHOR_NAME="test" GIT_AUTHOR_EMAIL="test@example.org"
export GIT_COMMITTER_NAME="test" GIT_COMMITTER_EMAIL="test@example.org"

# commit <title>: commit the whole tree.
commit() {
  git add -A
  git commit --quiet -m "$1"
}

main() {
  local app="$1"
  cd "$(mktemp -d)"
  git init --quiet --initial-branch=main
  echo zero >file
  commit "area: Add the file"
  git switch --quiet --create topic
  echo one >file
  commit "area: Change the file"

  expect fail "base 'nowhere' is not a commit" "${app}" nowhere
  expect pass "1 commits in main..HEAD are clean" "${app}" main
  expect pass "1 commits in main..HEAD are clean" "${app}"

  # The base of one branch goes before the base of the project.
  git config branch.topic.reviewBase HEAD
  expect pass "no commits in HEAD..HEAD" "${app}"
  git config --unset branch.topic.reviewBase

  # The app finds the rules from any directory of the checkout.
  mkdir below
  cd below
  expect pass "1 commits in main..HEAD are clean" "${app}"
  cd ..

  echo two >file
  commit "wip"
  expect fail "UT1" "${app}"

  exit "${failures}"
}

main "$@"
