#!/usr/bin/env bash
# The classes a run takes part in, printed as a JSON array of text, in the
# order base portability pair-wise ahead, none twice. Inputs come in the
# environment:
#   EVENT        the event name (github.event_name)
#   SCHEDULE     a schedule run's cron string (github.event.schedule), empty for
#                any other event
#   BASE_REF     a pull request's target branch
#   LABELS       the pull request's label names as a JSON array of text, or
#                empty or the JSON null (both mean no labels)
#   INPUTS_PROD_BRANCH  the production branch (default prod)
# The rule, in this order:
#   workflow_dispatch: all four. A person starting the run asked for the
#     whole gate.
#   schedule: a cron that names a weekday but no day of the month (a weekly
#     run) takes base and portability; any other schedule (a monthly run, one
#     the cron of this repository does not know) takes all four.
#   a pull_request whose BASE_REF is INPUTS_PROD_BRANCH: all four.
#   any other event: base portability.
#   then, on a pull_request, each label adds its class: test-pair-wise adds
#   pair-wise, test-ahead adds ahead, test-all adds both.
# LABELS that is not a JSON array of text exits 1. Needs jq when LABELS is
# not empty.
set -euo pipefail

known="base portability pair-wise ahead"
event="${EVENT:-}"
schedule="${SCHEDULE:-}"
prod="${INPUTS_PROD_BRANCH:-prod}"
labels="${LABELS:-}"

if [ "$labels" = null ]; then labels=""; fi
if [ -n "$labels" ]; then
  if ! jq -e 'type == "array" and all(.[]; type == "string")' <<< "$labels" > /dev/null 2>&1; then
    echo "::error::run-classes: labels are not a JSON array of text: $labels" >&2
    exit 1
  fi
fi

has_base=false
has_portability=false
has_pair_wise=false
has_ahead=false

# add <class>: put a class in the set.
add() {
  case "$1" in
    base) has_base=true ;;
    portability) has_portability=true ;;
    pair-wise) has_pair_wise=true ;;
    ahead) has_ahead=true ;;
  esac
}

all_four() {
  local c
  for c in $known; do add "$c"; done
}

if [ "$event" = workflow_dispatch ]; then
  all_four
elif [ "$event" = schedule ]; then
  # A cron of five fields naming a weekday but no day of the month is the
  # weekly run: the base and portability rows on the images of the week.
  weekly=false
  read -r _f1 _f2 _f3 _f4 _f5 _rest <<EOF
$schedule
EOF
  if [ "${_f3:-}" = "*" ] && [ -n "${_f5:-}" ] && [ "$_f5" != "*" ]; then
    weekly=true
  fi
  if [ "$weekly" = true ]; then
    add base
    add portability
  else
    all_four
  fi
elif { [ "$event" = pull_request ] && [ "${BASE_REF:-}" = "$prod" ]; }; then
  all_four
else
  add base
  add portability
fi

if [ "$event" = pull_request ] && [ -n "$labels" ]; then
  while IFS= read -r label; do
    case "$label" in
      test-pair-wise) add pair-wise ;;
      test-ahead) add ahead ;;
      test-all) add pair-wise; add ahead ;;
    esac
  done < <(jq -r '.[]' <<< "$labels")
fi

out=""
if [ "$has_base" = true ]; then out="$out base"; fi
if [ "$has_portability" = true ]; then out="$out portability"; fi
if [ "$has_pair_wise" = true ]; then out="$out pair-wise"; fi
if [ "$has_ahead" = true ]; then out="$out ahead"; fi
out="${out# }"
jq -cn --arg list "$out" 'if $list == "" then [] else $list | split(" ") end'
