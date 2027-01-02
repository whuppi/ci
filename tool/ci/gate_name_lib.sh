#!/usr/bin/env bash
# The one form of a gate's name, for the scripts that read or check it. Sourced.
#
# A gate is the job named `gate: <workflow name>`. In a workflow that runs on
# pull_request, the name ends with GATE_BASE_SUFFIX, an expression that GitHub
# turns into " into <base branch>" on a pull request and into nothing on any
# other event. So a ruleset requires, on each branch, the gate that was judged
# for that branch: GitHub's required checks read the newest run of a workflow
# on a commit, whichever pull request started it, and a commit can be the head
# of pull requests into two branches, or of one whose base was changed.
#
# On a draft pull request it turns into ", a draft: no row ran" instead. A draft
# runs no row, so the name a ruleset requires is never reported on one: the check
# waits, neither green nor red, until "Ready for review" starts a run that judges.
GATE_BASE_SUFFIX='${{ github.event.pull_request.draft && '"'"', a draft: no row ran'"'"' || (github.base_ref && format('"'"' into {0}'"'"', github.base_ref) || '"''"') }}'

# gate_name_into <name as the workflow writes it> <base branch>: the name the
# job carries on a pull request into the branch.
gate_name_into() {
  local name="$1"
  case "$name" in
    *"$GATE_BASE_SUFFIX") printf '%s into %s\n' "${name%"$GATE_BASE_SUFFIX"}" "$2" ;;
    *) printf '%s\n' "$name" ;;
  esac
}
