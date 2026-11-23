# shellcheck shell=bash
# Exercise the sync and its two checks on scratch projects.
#
# Usage: run.sh <sync.py> <facts-template> <sync-a> <sync-b> <sync-owned>
#          <files-a> <files-b> <files-owned>
#
# A holds the fixture sets core, scoped and required. B holds core only.
# Owned is B with `.claude/rules/general.md` excluded. Each case makes
# a project of its own, so that no case reads what another left.
set -euo pipefail

# shellcheck source=tests/expect.sh
source "$(dirname "${BASH_SOURCE[0]}")/../expect.sh"

readonly SYNC_PY="$1" FACTS="$2" SYNC_A="$3" SYNC_B="$4" SYNC_OWNED="$5"
readonly FILES_A="$6" FILES_B="$7" FILES_OWNED="$8"
readonly HOOK=".claude/hooks/gate_invocation.sh"
readonly GENERAL=".claude/rules/general.md"

WORK="$(mktemp -d)"
readonly WORK
# The settings that the setup check holds a project's settings against.
readonly WANTED_SETTINGS="${WORK}/wanted-settings.json"

# fill_facts <project>: give every fact of the template a value.
fill_facts() {
  sed -i 's/<fill in>/none/' "$1/.claude/project.md"
}

# synced_project <name>: make a project, sync A into it, fill in its
# facts and print its path.
synced_project() {
  local project="${WORK}/$1"
  mkdir "${project}"
  "${SYNC_A}" "${project}" >/dev/null
  fill_facts "${project}"
  echo "${project}"
}

# keep_wanted_settings: keep the settings that a first sync of A
# writes, which are the ones A wants.
keep_wanted_settings() {
  mkdir "${WORK}/wanted"
  "${SYNC_A}" "${WORK}/wanted" >/dev/null
  cp "${WORK}/wanted/.claude/settings.json" "${WANTED_SETTINGS}"
}

# drift <pinned-tree> <project>
# shellcheck disable=SC2329  # called through expect
drift() {
  python3 "${SYNC_PY}" --pinned "$1" check-drift "$2"
}

# setup <pinned-tree> <project>
# shellcheck disable=SC2329  # called through expect
setup() {
  python3 "${SYNC_PY}" --pinned "$1" check-setup --facts "${FACTS}" \
    --settings "${WANTED_SETTINGS}" "$2"
}

# A first sync writes the files, the manifest, the link and the two
# files the project owns. The setup check fails until the facts of the
# template have values.
test_first_sync() {
  local project="${WORK}/first"
  mkdir "${project}"
  expect fail "no .claude/doctrine.lock" drift "${FILES_A}" "${project}"
  expect pass "6 written, 0 removed, 6 files managed" "${SYNC_A}" "${project}"
  expect pass "Say hello." cat "${project}/.agents/skills/hello/SKILL.md"
  expect pass "- Review base: " cat "${project}/.claude/project.md"
  expect pass "${HOOK}" cat "${project}/.claude/settings.json"
  expect pass "" drift "${FILES_A}" "${project}"
  expect fail "has no value for the fact 'Review base'" \
    setup "${FILES_A}" "${project}"
  fill_facts "${project}"
  expect pass "" setup "${FILES_A}" "${project}"
  expect pass "0 written, 0 removed" "${SYNC_A}" "${project}"
}

# A scoped set takes its default paths, or the project's.
test_rule_scopes() {
  local rules
  rules="$(synced_project scopes)/.claude/rules"
  expect pass '  - "**/*.x"' cat "${rules}/scoped.md"
  expect pass '  - "fw/**/*.x"' cat "${rules}/required.md"
  expect pass "A rule that loads everywhere." head -n 1 "${rules}/general.md"
}

# A hand edit stops the sync, survives it, and fails the drift check.
test_hand_edit() {
  local project
  project="$(synced_project hand-edit)"
  echo "local edit" >>"${project}/${GENERAL}"
  expect fail "${GENERAL}: edited by hand" "${SYNC_A}" "${project}"
  expect pass "local edit" cat "${project}/${GENERAL}"
  expect fail "differs: ${GENERAL}" drift "${FILES_A}" "${project}"
}

# A missing synced file fails the drift check and a sync restores it.
test_missing_file() {
  local project
  project="$(synced_project missing-file)"
  rm "${project}/.claude/rules/scoped.md"
  expect fail "missing: .claude/rules/scoped.md" drift "${FILES_A}" "${project}"
  expect pass "1 written, 0 removed" "${SYNC_A}" "${project}"
}

# A file the project already had is not overwritten.
test_foreign_file() {
  local project="${WORK}/foreign"
  mkdir "${project}"
  echo "the project's own" >"${project}/.gitlint"
  expect fail ".gitlint: exists and was not written by the sync" \
    "${SYNC_B}" "${project}"
  expect pass "the project's own" cat "${project}/.gitlint"
}

# Dropping sets removes their files and nothing else.
test_dropped_sets() {
  local project
  project="$(synced_project dropped-sets)"
  echo "the project's own rule" >"${project}/.claude/rules/local.md"
  expect fail "stale: .claude/doctrine.lock" drift "${FILES_B}" "${project}"
  expect pass "0 written, 2 removed, 4 files managed" "${SYNC_B}" "${project}"
  expect fail "No such file" cat "${project}/.claude/rules/scoped.md"
  expect pass "the project's own rule" cat "${project}/.claude/rules/local.md"
  expect pass "" drift "${FILES_B}" "${project}"
}

# A synced file the project takes over is kept, edited or not.
test_owned_file() {
  local project
  project="$(synced_project owned-file)"
  echo "local edit" >>"${project}/${GENERAL}"
  expect pass "0 written, 2 removed, 3 files managed" \
    "${SYNC_OWNED}" "${project}"
  expect pass "local edit" cat "${project}/${GENERAL}"
  expect pass "" drift "${FILES_OWNED}" "${project}"
}

# A facts file with a fact missing fails the setup check alone.
test_missing_fact() {
  local project
  project="$(synced_project missing-fact)"
  sed -i '/^- Git absorb: /d' "${project}/.claude/project.md"
  expect fail "lacks the fact 'Git absorb'" setup "${FILES_A}" "${project}"
  expect pass "" drift "${FILES_A}" "${project}"
}

# Settings that do not run a synced hook are named by the sync and
# fail the setup check. The sync does not change them.
test_settings_without_hook() {
  local project message="settings.json does not run ${HOOK}"
  project="$(synced_project settings)"
  echo '{}' >"${project}/.claude/settings.json"
  expect pass "${message}" "${SYNC_A}" "${project}"
  expect fail "${message}" setup "${FILES_A}" "${project}"
  expect pass "{}" cat "${project}/.claude/settings.json"
}

# Settings that name the hook and do not run it as the sync would
# fail the setup check: a permission, another matcher, another program.
test_settings_with_another_entry() {
  local project settings message="settings.json does not run ${HOOK}"
  project="$(synced_project settings-entry)"
  settings="${project}/.claude/settings.json"
  expect pass "" setup "${FILES_A}" "${project}"
  echo "{\"permissions\": {\"allow\": [\"Read(${HOOK})\"]}}" >"${settings}"
  expect fail "${message}" setup "${FILES_A}" "${project}"
  sed 's/"Bash"/"Edit"/' "${WANTED_SETTINGS}" >"${settings}"
  expect fail "${message}" setup "${FILES_A}" "${project}"
  sed 's/"bash /"sh /' "${WANTED_SETTINGS}" >"${settings}"
  expect fail "set the command to: bash " setup "${FILES_A}" "${project}"
  sed 's/"Bash"/"Edit|Bash"/' "${WANTED_SETTINGS}" >"${settings}"
  expect pass "" setup "${FILES_A}" "${project}"
}

main() {
  keep_wanted_settings
  test_first_sync
  test_rule_scopes
  test_hand_edit
  test_missing_file
  test_foreign_file
  test_dropped_sets
  test_owned_file
  test_missing_fact
  test_settings_without_hook
  test_settings_with_another_entry
  exit "${failures}"
}

main "$@"
