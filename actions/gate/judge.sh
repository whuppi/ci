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
#   the links of a chain of draws (the table's `draw`) are judged as one: exactly
#     one draw ran the row and succeeded, every one before it succeeded and gave its
#     runner back, every one after it is skipped. A draw's result is read first and its
#     output second, since a cancelled draw hands out outputs too. Its output gave_back
#     is `false` when it ran the row and `true` when it gave the runner back; a draw
#     that succeeded and says anything else, or nothing, is red: nothing shows that the
#     row ran.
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

chain_of() {
  jq -r --arg j "$1" '.jobs[] | select(.id == $j) | .draw.chain // ""' "$TABLE"
}

# waits_met <job>: every job the table says it waits for succeeded, a link of another
# chain that was not needed (skipped) too.
waits_met() {
  local waited
  while IFS= read -r waited; do
    [ -n "$waited" ] || continue
    case "$(result_of "$waited")" in
      success) ;;
      skipped) [ -n "$(chain_of "$waited")" ] || return 1 ;;
      *) return 1 ;;
    esac
  done < <(jq -r --arg j "$1" '.jobs[] | select(.id == $j) | .waits_for[]' "$TABLE")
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
  [ -z "$(chain_of "$job")" ] || continue  # passes: its chain is judged below, as one

  if listed "$job"; then
    case "$result" in
      success) ;;
      skipped)
        ! waits_met "$job" ||
          fail_job "$job" "is skipped, but the plan lists it and every job it waits for succeeded"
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

# judge_chain <id of its first link>
judge_chain() {
  local links=() link result said ran="" skipped="" k=0 plan_lists=0
  while IFS= read -r link; do links+=("$link"); done < <(jq -r --arg c "$1" '[.jobs[] | select(.draw.chain? == $c)] | sort_by(.draw.k)[].id' "$TABLE")
  for link in "${links[@]}"; do
    ! listed "$link" || plan_lists=$((plan_lists + 1))
  done
  if [ "$plan_lists" = 0 ]; then
    for link in "${links[@]}"; do
      [ "$(result_of "$link")" = skipped ] || fail_job "$link" "is $(result_of "$link"), but the plan does not list it: it ran outside the plan"
    done
    return 0  # passes: the chain's verdict is made
  fi
  [ "$plan_lists" = "${#links[@]}" ] || fail_job "$1" "is a chain of which the plan lists only some draws"
  for link in "${links[@]}"; do
    k=$((k + 1))
    result="$(result_of "$link")"
    if [ -n "$ran" ] || [ -n "$skipped" ]; then
      [ "$result" = skipped ] || fail_job "$link" "is $result, but an earlier draw already ended the chain"
    elif [ "$result" = skipped ]; then
      if [ "$k" = 1 ] && ! waits_met "$link"; then
        skipped=1
      else
        fail_job "$link" "is skipped, but the draw before it gave its runner back, or it waits for nothing"
        skipped=1
      fi
    elif [ "$result" != success ]; then
      if [ "$(class_of "$link")" = ahead ]; then
        printf '::warning::needed job %s is %s; informs: the next system breaks this; it does not block\n' "$link" "$result"
      else
        fail_job "$link" "is $result, but the plan lists it"
      fi
      ran="$link"
    else
      said="$(jq -r --arg j "$link" '.[$j].outputs.gave_back // ""' <<<"$NEEDS")"
      case "$said" in
        true) ;;
        false)
          ran="$link"
          printf 'gate: draw %s of %s ran %s; found: %s\n' "$k" "${#links[@]}" "$1" \
            "$(jq -r --arg j "$link" '.[$j].outputs.found // "?"' <<<"$NEEDS")" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
          ;;
        *)
          ran="$link"
          fail_job "$link" "succeeded and does not say whether it ran the row or gave its runner back (its output gave_back is '$said', not true or false): the step that runs actions/row in the row_steps file needs id: row, and that action writes the output"
          ;;
      esac
    fi
  done
  [ -n "$ran" ] || [ -n "$skipped" ] || fail_job "$1" "is a chain in which no draw ran the row"
}

while IFS= read -r first; do
  [ -n "$first" ] || continue
  judge_chain "$first"
done < <(jq -r --argjson needed "$(jq -c 'keys' <<<"$NEEDS")" --argjson listed "$JOBS" \
  '[.jobs[] | select(.draw? != null and (.id as $id | ($needed + $listed) | index($id) != null)) | .draw.chain] | unique[]' "$TABLE")

exit "$status"
