#!/usr/bin/env bash
# Judges the jobs a gate needs against the run's plan. Inputs come in the
# environment:
#   NEEDS  the needs context of the gate, toJSON(needs)
#   JOBS   the plan's jobs output, a JSON array of text: the table job ids this
#          run takes. Empty in a workflow with no plan.
#   TABLE  the plan table, read from the workspace (default tool/support.plan.json)
# The plan's `_switch` among its runners, when it is there, goes to the log and the summary.
# With no JOBS, every needed job must succeed, and no table is read. A plan that
# failed gives no JOBS either, and is a needed job that did not succeed.
# With JOBS, the rules for each needed job:
#   plan: must succeed.
#   a job the table does not name (a static job): must succeed; skipped fails.
#   a table job the plan lists: must succeed. Skipped is allowed only when a job
#     it waits for did not succeed, and that job is judged on its own.
#   a table job the plan does not list: must be skipped.
#   an ahead job that failed or was cancelled prints a warning and never fails
#     the gate; every other rule still holds for it.
# Each failing job is named on stderr; the exit status is 1 when any fails.
set -euo pipefail

status=0

# The plan's decision about the virtual Macs, repeated in the gate's summary: the plan
# puts it in its runners under `_switch`.
macs="$(jq -r '.plan.outputs.runners // "" | try (fromjson | ._switch // "") catch ""' <<<"${NEEDS:-null}" 2>/dev/null || true)"
if [ -n "$macs" ]; then
  echo "gate: virtual Macs $macs"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then printf 'Virtual Macs: %s\n' "$macs" >> "$GITHUB_STEP_SUMMARY"; fi
fi

fail_job() {
  printf 'needed job %s %s\n' "$1" "$2" >&2
  status=1
}

if [ -z "${NEEDS:-}" ] || ! jq -e 'type == "object"' >/dev/null <<<"$NEEDS"; then
  echo "gate: needs is not a JSON object" >&2
  exit 1
fi
if [ -z "${JOBS:-}" ]; then
  while IFS=$'\t' read -r job result; do
    [ "$result" = success ] || fail_job "$job" "is ${result:-missing}, but every job of a workflow with no plan must run"
  done < <(jq -r 'to_entries[] | .key + "\t" + (.value.result // "")' <<<"$NEEDS")
  exit "$status"  # passes: 1 when a needed job did not succeed
fi
jq -e 'type == "array" and all(.[]; type == "string")' >/dev/null 2>&1 <<<"${JOBS:-}" \
  || { echo "gate: jobs is not a JSON array of text: ${JOBS:-}" >&2; exit 1; }
[ -f "${TABLE:-}" ] || { echo "gate: the plan table ${TABLE:-} is missing" >&2; exit 1; }
jq -e '.jobs | type == "array"' "$TABLE" >/dev/null 2>&1 \
  || { echo "gate: the plan table $TABLE has no jobs array" >&2; exit 1; }

result_of() {
  jq -r --arg j "$1" '.[$j].result // ""' <<<"$NEEDS"
}

listed() {
  jq -e --arg j "$1" 'index($j) != null' >/dev/null <<<"$JOBS"
}

in_table() {
  jq -e --arg j "$1" 'any(.jobs[]; .id == $j)' >/dev/null "$TABLE"
}

class_of() {
  jq -r --arg j "$1" '.jobs[] | select(.id == $j) | .class' "$TABLE"
}

plan_result="$(result_of plan)"
if [ "$plan_result" != success ]; then
  fail_job plan "is ${plan_result:-missing}; the gate judges every job against the plan"
fi

while IFS=$'\t' read -r job result; do
  [ -n "$job" ] || continue
  [ "$job" = plan ] && continue

  if ! in_table "$job"; then
    [ "$result" = success ] || fail_job "$job" "is $result, but a static job must run"
    continue
  fi

  if listed "$job"; then
    case "$result" in
      success) ;;
      skipped)
        waited_failed=0
        while IFS= read -r waited; do
          [ -n "$waited" ] || continue
          [ "$(result_of "$waited")" = success ] || waited_failed=1
        done < <(jq -r --arg j "$job" '.jobs[] | select(.id == $j) | .waits_for[]' "$TABLE")
        [ "$waited_failed" = 1 ] \
          || fail_job "$job" "is skipped, but the plan lists it and every job it waits for succeeded"
        ;;
      *)
        if [ "$(class_of "$job")" = ahead ]; then
          printf '::warning::needed job %s is %s; informs: the next system breaks this; it does not block\n' "$job" "$result"
        else
          fail_job "$job" "is $result, but the plan lists it"
        fi
        ;;
    esac
  else
    [ "$result" = skipped ] \
      || fail_job "$job" "is $result, but the plan does not list it: it ran outside the plan"
  fi
done < <(jq -r 'to_entries[] | .key + "\t" + (.value.result // "")' <<<"$NEEDS")

exit "$status"
