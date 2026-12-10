#!/usr/bin/env bash
# decide.sh: whether a matrix row runs. Inputs come in the environment:
#   NAME             the row's display name
#   FILTER           'all', empty, or text the name must contain
#   PORTABILITY      the run's portability toggle
#   ROW_PORTABILITY  whether a hand-written row is a portability row
#   ROW_CLASS        the row's class: base, portability, pair-wise or ahead
#   CLASSES          the classes this run includes, separated by spaces
#   ROW              optional: the matrix row as a JSON object; its name,
#                    class and portability win over NAME, ROW_CLASS and
#                    ROW_PORTABILITY
# Writes match=true or match=false to $GITHUB_OUTPUT. An unknown class, or a
# ROW that is not a JSON object, exits 1.
set -euo pipefail

allowed="base portability pair-wise ahead"
name="${NAME:-}"
row_class="${ROW_CLASS:-}"
row_portability="${ROW_PORTABILITY:-}"
row="${ROW:-}"
if [ -n "$row" ]; then
  if [ "$(jq -r 'type' <<< "$row" 2>/dev/null || true)" != object ]; then
    echo "::error::the row is not a JSON object"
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
  echo "::error::unknown class \"$row_class\": the classes are base, portability, pair-wise and ahead"
  exit 1
fi

included=""
for c in ${CLASSES:-base portability}; do
  if [ "$c" = "portability" ] && [ "${PORTABILITY:-}" != "true" ]; then continue; fi
  included="$included $c"
done
included="${included# }"

in_run=false
for c in $included; do
  [ "$c" = "$row_class" ] && in_run=true
done
if [ "$in_run" != true ]; then
  echo "Skipped: class $row_class is not in this run ($included)"
  echo "match=false" >> "$GITHUB_OUTPUT"
  exit 0
fi

filter="${FILTER:-}"
if [ "$filter" = "all" ] || [ -z "$filter" ]; then
  echo "match=true" >> "$GITHUB_OUTPUT"
elif grep -qiF -- "$filter" <<< "$name"; then
  echo "match=true" >> "$GITHUB_OUTPUT"
else
  echo "Skipped by filter: $filter ∉ $name"
  echo "match=false" >> "$GITHUB_OUTPUT"
fi
