#!/usr/bin/env bash
# decide.sh: whether a row runs. Inputs come in the environment:
#   INPUTS_NAME             the row's display name
#   INPUTS_FILTER           'all', empty, or text the name must contain
#   INPUTS_PORTABILITY      the run's portability toggle
#   INPUTS_ROW_PORTABILITY  whether a hand-written row is a portability row
#   INPUTS_CLASS        the row's class: base, portability, pair-wise or ahead
#   CLASSES          the classes this run includes, separated by spaces
#   INPUTS_ROW              optional: the row as a JSON object; its name,
#                    class and portability win over INPUTS_NAME, INPUTS_CLASS and
#                    INPUTS_ROW_PORTABILITY
# Writes match=true or match=false to the file RESULT_FILE names (the action sets
# it to GITHUB_OUTPUT). An unknown class, or a
# INPUTS_ROW that is not a JSON object, exits 1.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

allowed="base portability pair-wise ahead"
name="${INPUTS_NAME:-}"
row_class="${INPUTS_CLASS:-}"
row_portability="${INPUTS_ROW_PORTABILITY:-}"
row="${INPUTS_ROW:-}"
if [ -n "$row" ]; then
  if [ "$(jq -r 'type' <<< "$row" 2>/dev/null || true)" != object ]; then
    echo "::error::matrix-filter: the row is not a JSON object" >&2
    exit 1
  fi
  if [ "$(jq -r 'has("name")' <<< "$row")" = true ]; then name="$(jq -r '.name | tostring' <<< "$row")"; fi
  if [ "$(jq -r 'has("class")' <<< "$row")" = true ]; then row_class="$(jq -r '.class | tostring' <<< "$row")"; fi
  if [ "$(jq -r 'has("portability")' <<< "$row")" = true ]; then row_portability="$(jq -r '.portability | tostring' <<< "$row")"; fi
fi

if [ -z "$row_class" ]; then
  if [ "$row_portability" = "true" ]; then row_class=portability; else row_class=base; fi
fi

known=false
for c in $allowed; do
  [ "$c" = "$row_class" ] && known=true
done
if [ "$known" != true ]; then
  echo "::error::matrix-filter: unknown class \"$row_class\": the classes are base, portability, pair-wise and ahead" >&2
  exit 1
fi

included=""
for c in ${CLASSES:-base portability}; do
  if [ "$c" = "portability" ] && [ "${INPUTS_PORTABILITY:-}" != "true" ]; then continue; fi
  included="$included $c"
done
included="${included# }"

in_run=false
for c in $included; do
  [ "$c" = "$row_class" ] && in_run=true
done
if [ "$in_run" != true ]; then
  echo "Skipped: class $row_class is not in this run ($included)"
  write_result match false
  exit 0
fi

filter="${INPUTS_FILTER:-}"
if [ "$filter" = "all" ] || [ -z "$filter" ]; then
  write_result match true
elif grep -qiF -- "$filter" <<< "$name"; then
  write_result match true
else
  echo "Skipped by filter: $filter ∉ $name"
  write_result match false
fi
