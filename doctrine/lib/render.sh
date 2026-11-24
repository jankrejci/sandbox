# shellcheck shell=bash
# Copy one set into the tree the sync installs.
#
# Usage: render.sh <set-dir> <out> [<frontmatter-file>]
#
#   <set>/skills/   ->  <out>/.claude/skills/
#   <set>/rules/    ->  <out>/.claude/rules/
#   <set>/hooks/    ->  <out>/.claude/hooks/
#   <set>/gitlint/  ->  <out>/
#
# With a frontmatter file, each rule gets it as its header. That is how
# a project's own paths become the scope of a shared rule.
set -euo pipefail

# place <source> <destination>: copy one file, and stop when another
# set has written the destination before.
place() {
  local source="$1" destination="$2"
  if [[ -e "${destination}" ]]; then
    echo "render: two sets provide ${destination}" >&2
    exit 1
  fi
  mkdir -p "$(dirname "${destination}")"
  cp "${source}" "${destination}"
  chmod 644 "${destination}"
}

# files_under <dir>: print the files under the directory, relative to
# it, or nothing when it does not exist.
files_under() {
  local dir="$1"
  if [[ -d "${dir}" ]]; then
    (cd "${dir}" && find . -type f -printf '%P\n' | LC_ALL=C sort)
  fi
}

# place_all <source-dir> <destination-dir>
place_all() {
  local source_dir="$1" destination_dir="$2"
  local file
  while IFS= read -r file; do
    place "${source_dir}/${file}" "${destination_dir}/${file}"
  done < <(files_under "${source_dir}")
}

# place_rules <rules-dir> <destination-dir> <frontmatter-file>: copy
# the rules with the header in front of each.
place_rules() {
  local rules_dir="$1" destination_dir="$2" frontmatter="$3"
  local file
  while IFS= read -r file; do
    if [[ "$(head -n 1 "${rules_dir}/${file}")" == "---" ]]; then
      echo "render: rules/${file} has its own header," \
        "but its set is scoped by paths" >&2
      exit 1
    fi
    cat "${frontmatter}" "${rules_dir}/${file}" >"${TMPDIR}/rule"
    place "${TMPDIR}/rule" "${destination_dir}/${file}"
  done < <(files_under "${rules_dir}")
}

main() {
  local set_dir="$1" out="$2" frontmatter="${3:-}"
  place_all "${set_dir}/skills" "${out}/.claude/skills"
  place_all "${set_dir}/hooks" "${out}/.claude/hooks"
  place_all "${set_dir}/gitlint" "${out}"
  if [[ -z "${frontmatter}" ]]; then
    place_all "${set_dir}/rules" "${out}/.claude/rules"
  else
    place_rules "${set_dir}/rules" "${out}/.claude/rules" "${frontmatter}"
  fi
}

main "$@"
