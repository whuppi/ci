#!/usr/bin/env bash
# Prints the labels the auto-close lifecycle sets, one key=name line each (fixed,
# kept and stale), read from tool/labels.json by role, for a workflow to write
# into its step outputs.
set -euo pipefail

labels="${BASH_SOURCE[0]%/*}/../labels.json"
for pair in fixed:fixed-stage kept:kept-stage stale:closing-mark; do
  key=${pair%%:*}
  role=${pair#*:}
  name=$(jq -r --arg r "$role" '.[] | select(.role == $r) | .name' "$labels")
  echo "$key=$name"
done
