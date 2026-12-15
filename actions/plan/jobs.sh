#!/usr/bin/env bash
# The table job ids this run takes, printed as a sorted JSON array of text:
# every job of the plan table whose class the run takes, minus the jobs whose
# grant writes (same_repository) when the run is a pull request from a fork.
# A pull request is from a fork unless its head repository is the repository
# the workflow runs in; an empty head repository (a deleted fork) is a fork,
# as resolve_runners.sh decides. Inputs come in the environment:
#   TABLE       the plan table (default tool/support.plan.json)
#   CLASSES     the run's classes, a JSON array of text (classes.sh prints it)
#   EVENT       the event name (github.event_name)
#   REPOSITORY  owner/name the workflow runs in
#   HEAD_REPO   owner/name the pull request's head branch lives in
# Needs jq. A table or a classes answer that is not what it should be exits 1.
set -euo pipefail

table="${TABLE:-tool/support.plan.json}"
classes="${CLASSES:-[]}"

[ -f "$table" ] || { echo "::error::plan: the plan table $table is missing" >&2; exit 1; }
jq -e '.jobs | type == "array"' "$table" > /dev/null 2>&1 \
  || { echo "::error::plan: the plan table $table has no jobs array" >&2; exit 1; }
jq -e 'type == "array" and all(.[]; type == "string")' <<< "$classes" > /dev/null 2>&1 \
  || { echo "::error::plan: the classes are not a JSON array of text: $classes" >&2; exit 1; }

fork=false
if [ "${EVENT:-}" = pull_request ]; then
  if ! { [ -n "${REPOSITORY:-}" ] && [ "${HEAD_REPO:-}" = "$REPOSITORY" ]; }; then
    fork=true
  fi
fi

jq -c --argjson classes "$classes" --argjson fork "$fork" '
  [ .jobs[]
    | select(.class as $c | $classes | index($c) != null)
    | select(($fork | not) or (.same_repository | not))
    | .id
  ] | sort' "$table"
