#!/usr/bin/env bash
# Fails when a needed job failed or was cancelled, and names each one; passes when every needed job succeeded or was skipped.
set -euo pipefail

bad="$(yq -p json -r 'to_entries[] | select(.value.result == "failure" or .value.result == "cancelled") | .key' <<<"$NEEDS")"

status=0
while IFS= read -r job; do
  [ -n "$job" ] || continue
  printf 'needed job %s failed or was cancelled\n' "$job" >&2
  status=1
done <<<"$bad"
exit "$status"
