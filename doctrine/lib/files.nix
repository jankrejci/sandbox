# The agent files: the skills and the rules of a project as one store
# path, which the sandbox binds into every session.
#
#   $out/skills/<name>/     one directory for each skill
#   $out/rules/<name>.md    one file for each rule, with its paths as
#                           the header
#   $out/rules/project.md   the facts of the project
{
  pkgs,
  # A name to the directory of the skill.
  skills,
  # A name to `{ source, paths }`. An empty list of paths loads the rule
  # in every session.
  rules,
  # The facts the shared skills leave open, from `agent.facts`.
  facts,
}:
let
  inherit (pkgs) lib;

  header =
    paths:
    lib.optionalString (paths != [ ]) ''
      ---
      paths:
      ${lib.concatMapStrings (path: "  - \"${path}\"\n") paths}---

    '';

  code = value: "`${value}`";

  factsRule = pkgs.writeText "project.md" ''
    # Project facts

    The shared skills read these facts where their text says "the
    project facts". They are set as `agent.facts` in the flake of this
    project. To change one, change it there.

    - Review base: ${code facts.reviewBase}
    - Git absorb: ${code facts.absorb}
    - Title prefixes: ${lib.concatMapStringsSep ", " code facts.titlePrefixes}
    - Architecture docs: ${
      if facts.architectureDocs == null then "none" else code facts.architectureDocs
    }

    One branch can override the review base with
    `git config branch.<name>.reviewBase <ref>`. A fact with the value
    `none` does not apply here, and a skill then says which step it
    skipped.
  '';

  placeSkill = name: source: ''
    if [[ ! -f ${source}/SKILL.md ]]; then
      echo "agent.skills.${name}: ${source} has no SKILL.md" >&2
      exit 1
    fi
    cp -r ${source} $out/skills/${lib.escapeShellArg name}
  '';

  # The header comes from `paths`, so a source with one of its own would
  # carry two.
  placeRule = name: rule: ''
    if [[ "$(head -n 1 ${rule.source})" == "---" ]]; then
      echo "agent.rules.${name}: the source has a header of its own." \
        "Give its paths as agent.rules.${name}.paths" >&2
      exit 1
    fi
    cat ${pkgs.writeText "header" (header rule.paths)} ${rule.source} \
      >$out/rules/${lib.escapeShellArg name}.md
  '';
in
assert lib.assertMsg (
  !rules ? project
) "agent.rules.project: the name belongs to the project facts";
pkgs.runCommand "agent-files" { } ''
  mkdir -p $out/skills $out/rules
  ${lib.concatStrings (lib.mapAttrsToList placeSkill skills)}
  ${lib.concatStrings (lib.mapAttrsToList placeRule rules)}
  cp ${factsRule} $out/rules/project.md
  chmod -R u+w $out
''
