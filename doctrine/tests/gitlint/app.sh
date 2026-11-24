# shellcheck shell=bash
# Run the gitlint app on a scratch repository, with each source of the
# review base.
#
# Usage: app.sh <gitlint.sh> <gitlint-dir>
set -euo pipefail

# shellcheck source=tests/expect.sh
source "$(dirname "${BASH_SOURCE[0]}")/../expect.sh"

export GIT_AUTHOR_NAME="test" GIT_AUTHOR_EMAIL="test@example.org"
export GIT_COMMITTER_NAME="test" GIT_COMMITTER_EMAIL="test@example.org"

# commit <title>: commit the whole tree.
commit() {
  git add -A
  git commit --quiet -m "$1"
}

# fact <value>: write a facts file with this review base.
fact() {
  mkdir -p .claude
  echo "- Review base: $1" >.claude/project.md
}

main() {
  local app="$1" gitlint_dir="$2"
  local -a lint=(bash "${app}")
  cd "$(mktemp -d)"
  git init --quiet --initial-branch=main
  cp -r "${gitlint_dir}/." .
  chmod -R u+w .
  commit "area: Add the rules"
  git switch --quiet --create topic
  echo one >file
  commit "area: Add the file"

  expect fail "no base given" "${lint[@]}"
  expect fail "base 'nowhere' is not a commit" "${lint[@]}" nowhere
  expect pass "1 commits in main..HEAD are clean" "${lint[@]}" main

  # shellcheck disable=SC2016  # the backticks are literal
  fact '`main`'
  expect pass "1 commits in main..HEAD are clean" "${lint[@]}"
  fact "main"
  expect pass "1 commits in main..HEAD are clean" "${lint[@]}"

  # The base of one branch goes before the fact.
  git config branch.topic.reviewBase HEAD
  expect pass "no commits in HEAD..HEAD" "${lint[@]}"
  git config --unset branch.topic.reviewBase

  echo two >file
  commit "wip"
  expect fail "UT1" "${lint[@]}" main

  exit "${failures}"
}

main "$@"
