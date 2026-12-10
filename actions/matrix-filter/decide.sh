#!/usr/bin/env bash
# decide.sh: whether a matrix row runs. Inputs come in the environment:
#   NAME             the row's display name
#   FILTER           'all', empty, or text the name must contain
#   PORTABILITY      the run's portability toggle
#   ROW_PORTABILITY  whether a hand-written row is a portability row
#   ROW_CLASS        the row's class: base, portability, pair-wise or ahead
#   CLASSES          the classes this run includes, separated by spaces
# Writes match=true or match=false to $GITHUB_OUTPUT. An unknown class exits 1.
set -euo pipefail

allowed="base portability pair-wise ahead"
row_class="${ROW_CLASS:-}"
if [ -z "$row_class" ]; then
  if [ "${ROW_PORTABILITY:-}" = "true" ]; then row_class=portability; else row_class=base; fi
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
elif grep -qiF -- "$filter" <<< "${NAME:-}"; then
  echo "match=true" >> "$GITHUB_OUTPUT"
else
  echo "Skipped by filter: $filter ∉ ${NAME:-}"
  echo "match=false" >> "$GITHUB_OUTPUT"
fi
