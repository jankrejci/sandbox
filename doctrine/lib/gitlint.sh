# shellcheck shell=bash
# Lint the commit messages in <base>..HEAD.
#
# Usage: gitlint.sh <config> <rules-dir> <project-base> [<base>]
#
# The base is the first of: the last argument, the
# `branch.<name>.reviewBase` git config of the current branch, and the
# review base of the project. gitlint.nix gives the first three
# arguments, so a person types only the base.
set -euo pipefail

# review_base <project-base>: print the base of the current branch.
review_base() {
  local project_base="$1" branch base=""
  branch="$(git symbolic-ref --quiet --short HEAD || true)"
  if [[ -n "${branch}" ]]; then
    base="$(git config --get "branch.${branch}.reviewBase" || true)"
  fi
  echo "${base:-${project_base}}"
}

main() {
  local config="$1" rules="$2" project_base="$3" base="${4:-}"
  if [[ -z "${base}" ]]; then
    base="$(review_base "${project_base}")"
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
  gitlint --config "${config}" --extra-path "${rules}" \
    --ignore-stdin --commits "${base}..HEAD"
  echo "gitlint: ${count} commits in ${base}..HEAD are clean"
}

main "$@"
