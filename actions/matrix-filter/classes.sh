#!/usr/bin/env bash
# classes.sh: the classes a run includes, printed on one line, separated by
# spaces, in the order base portability pair-wise ahead, none twice. Inputs
# come in the environment:
#   EVENT        the event name (github.event_name)
#   BASE_REF     a pull request's target branch
#   LABELS       the pull request's label names as a JSON array of text, or
#                empty or the JSON null (both mean no labels)
#   INPUTS_PROD_BRANCH  the production branch (default prod)
#   INPUTS_CLASSES    classes the caller asked for, separated by spaces, or empty
# The rule, in this order:
#   INPUTS_CLASSES not empty: exactly those, labels are not added.
#   schedule, or a pull_request whose BASE_REF is INPUTS_PROD_BRANCH:
#     base portability pair-wise ahead
#   any other event: base portability
#   then, on a pull_request, each label adds its class: rows-pair-wise adds
#   pair-wise, rows-ahead adds ahead, rows-all adds both.
# An unknown requested class, or LABELS that is not a JSON array of text,
# exits 1. Needs jq when LABELS is not empty.
set -euo pipefail

known="base portability pair-wise ahead"
event="${EVENT:-}"
prod="${INPUTS_PROD_BRANCH:-prod}"
requested="${INPUTS_CLASSES:-}"
labels="${LABELS:-}"

if [ "$labels" = null ]; then labels=""; fi
if [ -n "$labels" ]; then
  if ! jq -e 'type == "array" and all(.[]; type == "string")' <<< "$labels" > /dev/null 2>&1; then
    echo "::error::matrix-filter: labels are not a JSON array of text: $labels" >&2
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

if [ -n "${requested// /}" ]; then
  for c in $requested; do
    ok=false
    for k in $known; do
      [ "$k" = "$c" ] && ok=true
    done
    if [ "$ok" != true ]; then
      echo "::error::matrix-filter: unknown class \"$c\": the classes are base, portability, pair-wise and ahead" >&2
      exit 1
    fi
    add "$c"
  done
else
  if [ "$event" = schedule ] || { [ "$event" = pull_request ] && [ "${BASE_REF:-}" = "$prod" ]; }; then
    for c in $known; do add "$c"; done
  else
    add base
    add portability
  fi
  if [ "$event" = pull_request ] && [ -n "$labels" ]; then
    while IFS= read -r label; do
      case "$label" in
        rows-pair-wise) add pair-wise ;;
        rows-ahead) add ahead ;;
        rows-all) add pair-wise; add ahead ;;
      esac
    done < <(jq -r '.[]' <<< "$labels")
  fi
fi

out=""
if [ "$has_base" = true ]; then out="$out base"; fi
if [ "$has_portability" = true ]; then out="$out portability"; fi
if [ "$has_pair_wise" = true ]; then out="$out pair-wise"; fi
if [ "$has_ahead" = true ]; then out="$out ahead"; fi
echo "${out# }"
