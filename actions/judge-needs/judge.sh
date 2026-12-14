#!/usr/bin/env bash
# Judges the jobs a gate needs. NEEDS is the needs context; CLASSES is the classes job's answer, a JSON array of the row classes the run took. The classes job must succeed. A job keyed rows-<class> (or rows-<class>-one-at-a-time) must succeed when its class was taken and be skipped when it was not, except the ahead class, which informs: a red ahead job of a taken class prints a warning and never fails the gate. Every other job must succeed or be skipped. Each failing job is named on stderr; the exit status is 1 when any fails.
set -euo pipefail

status=0

fail_job() {
  printf 'needed job %s %s\n' "$1" "$2" >&2
  status=1
}

taken="$(yq -p json -r '.[]' <<<"$CLASSES")"
rows="$(yq -p json -r 'to_entries[] | .key + "\t" + (.value.result // "")' <<<"$NEEDS")"

saw_classes=0
while IFS=$'\t' read -r job result; do
  [ -n "$job" ] || continue
  if [ "$job" = classes ]; then
    saw_classes=1
    [ "$result" = success ] || fail_job classes "is $result; the run has no row classes to judge"
    continue
  fi
  class=""
  case "$job" in
    rows-*) class="${job#rows-}"; class="${class%-one-at-a-time}" ;;
  esac
  if [ "$class" = ahead ]; then
    if grep -Fxq -- ahead <<<"$taken" && [ "$result" != success ]; then
      printf '::warning::needed job %s is %s; informs: the next system breaks this; it does not block\n' "$job" "$result"
    fi
    continue
  fi
  if [ -z "$class" ]; then
    case "$result" in
      success | skipped) ;;
      failure | cancelled) fail_job "$job" "failed or was cancelled" ;;
      *) fail_job "$job" "has result $result" ;;
    esac
  elif grep -Fxq -- "$class" <<<"$taken"; then
    [ "$result" = success ] || fail_job "$job" "is $result, but its class $class was taken"
  else
    [ "$result" = skipped ] || fail_job "$job" "is $result, but its class $class was not taken"
  fi
done <<<"$rows"

if [ "$saw_classes" -eq 0 ]; then
  echo "needed job classes is missing; the gate must need the classes job" >&2
  status=1
fi
exit "$status"
