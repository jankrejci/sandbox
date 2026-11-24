# shellcheck shell=bash
# Lint the commit messages in <base>..HEAD with the project's .gitlint.
#
# Usage: gitlint [<base>]
#
# The base is the first of: the argument, the `branch.<name>.reviewBase`
# git config of the current branch, and the `Review base` fact in
# `.claude/project.md`.
set -euo pipefail

# review_base: print the base of the current branch, or nothing.
review_base() {
  local branch base=""
  branch="$(git symbolic-ref --quiet --short HEAD || true)"
  if [[ -n "${branch}" ]]; then
    base="$(git config --get "branch.${branch}.reviewBase" || true)"
  fi
  if [[ -z "${base}" && -f .claude/project.md ]]; then
    base="$(sed -n 's/^- Review base: //p' .claude/project.md | head -n 1)"
    # The fact may stand in backticks, as it does in the template.
    base="${base//\`/}"
  fi
  echo "${base}"
}

main() {
  # gitlint resolves `extra-path` against the working directory.
  cd "$(git rev-parse --show-toplevel)"

  local base="${1:-}"
  if [[ -z "${base}" ]]; then
    base="$(review_base)"
  fi
  if [[ -z "${base}" ]]; then
    echo "gitlint: no base given, and none in" \
      "branch.<name>.reviewBase or .claude/project.md" >&2
    exit 2
  fi
  if ! git rev-parse --verify --quiet "${base}^{commit}" >/dev/null; then
    echo "gitlint: base '${base}' is not a commit" >&2
    exit 2
  fi

  local count
  count="$(git rev-list --count "${base}..HEAD")"
  if (( count == 0 )); then
    echo "gitlint: no commits in ${base}..HEAD"
    return
  fi
  # Without the flag, gitlint lints piped input in place of the range.
  gitlint --ignore-stdin --commits "${base}..HEAD"
  echo "gitlint: ${count} commits in ${base}..HEAD are clean"
}

main "$@"
