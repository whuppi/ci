#!/usr/bin/env bash
# Checks what run-classes answered on a real event for a run of this repository.
#
# The classes job of self-check.yml runs the action on the event of the run,
# where the pull request's labels are what the runner hands over, and passes
# its output here. Every event of this repository takes base and portability,
# so the array must be valid JSON of text whose first two classes are exactly
# those; a label, a schedule or a manual run adds more after them. It fails
# with `::error::run-classes: <what was wanted and what was found>`.
#
# An inert run (every changed file matches the model's inert globs) answers []
# and passes only when the action said inert: true; an empty array without
# that flag fails.
#
# Env: RUN_CLASSES_CLASSES  the action's classes output, a JSON array of text
#      RUN_CLASSES_INERT    the action's inert output, true or false (default false)
#
# Usage: RUN_CLASSES_CLASSES='["base","portability"]' check_classes.sh
set -euo pipefail

die() {
  echo "::error::run-classes: $*" >&2
  exit 1
}

classes="${RUN_CLASSES_CLASSES:-}"
inert="${RUN_CLASSES_INERT:-false}"
echo "classes: $classes"

if ! jq -e 'type == "array" and all(.[]; type == "string")' <<< "$classes" > /dev/null 2>&1; then
  die "the classes are not a JSON array of text: $classes"
fi
case "$inert" in
  true | false) ;;
  *) die "the inert flag must be true or false, the action said '$inert'" ;;
esac
if [ "$inert" = true ]; then
  jq -e 'length == 0' <<< "$classes" > /dev/null 2>&1 || die "the run is inert, so its classes must be [], the action said '$classes'"
  echo "run-classes: the run is inert, so it takes no class"
  exit 0
fi
first="$(jq -r '.[0] // "none"' <<< "$classes")"
second="$(jq -r '.[1] // "none"' <<< "$classes")"
[ "$first" = base ] || die "the run's classes must begin with base, the action said '$classes'"
[ "$second" = portability ] || die "the run's classes must continue with portability, the action said '$classes'"
echo "run-classes: the classes begin with base and portability"
