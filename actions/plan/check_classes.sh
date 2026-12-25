#!/usr/bin/env bash
# Checks what plan answered on a real event for a run of this repository.
#
# The plan job of checks.yml runs the action on the event of the run,
# where the pull request's labels are what the runner hands over, and passes
# its output here. Every event of this repository takes base and portability,
# so the array must be valid JSON of text whose first two classes are exactly
# those; a label, a schedule or a manual run adds more after them. It fails
# with `::error::plan: <what was wanted and what was found>`.
#
# An unread run (every changed file is unread) answers [] and passes only when
# the action said unread: true; an empty array without that flag fails.
#
# Env: PLAN_CLASSES  the action's classes output, a JSON array of text
#      PLAN_UNREAD   the action's unread output, true or false (default false)
#
# Usage: PLAN_CLASSES='["base","portability"]' check_classes.sh
set -euo pipefail

die() {
  echo "::error::plan: $*" >&2
  exit 1
}

classes="${PLAN_CLASSES:-}"
unread="${PLAN_UNREAD:-false}"
echo "classes: $classes"

if ! jq -e 'type == "array" and all(.[]; type == "string")' <<< "$classes" > /dev/null 2>&1; then
  die "the classes are not a JSON array of text: $classes"
fi
case "$unread" in
  true | false) ;;
  *) die "the unread flag must be true or false, the action said '$unread'" ;;
esac
if [ "$unread" = true ]; then
  jq -e 'length == 0' <<< "$classes" > /dev/null 2>&1 || die "the run is unread, so its classes must be [], the action said '$classes'"
  echo "plan: the run is unread, so it takes no class"
  exit 0  # passes: an unread run takes no class, which was checked above
fi
first="$(jq -r '.[0] // "none"' <<< "$classes")"
second="$(jq -r '.[1] // "none"' <<< "$classes")"
[ "$first" = base ] || die "the run's classes must begin with base, the action said '$classes'"
[ "$second" = portability ] || die "the run's classes must continue with portability, the action said '$classes'"
echo "plan: the classes begin with base and portability"
