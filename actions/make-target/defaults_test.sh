#!/usr/bin/env bash
# actions/run repeats the android-emulator capability's default API level,
# since an empty `with:` value does not fall back to an input's default.
# This fails when the two numbers differ.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
theirs="$(awk '/^  api-level:/{f=1} f && /default:/{gsub(/[^0-9]/,""); print; exit}' "$ROOT/actions/capabilities/android-emulator/action.yml")"
ours="$(grep -o "steps.row.outputs.api-level || '[0-9]*'" "$ROOT/actions/run/action.yml" | grep -o "[0-9][0-9]*" | sort -u)"
[ -n "$theirs" ] || { echo "FAIL: no default api-level found in the capability" >&2; exit 1; }
[ "$ours" = "$theirs" ] || { echo "FAIL: actions/run falls back to API '$ours', the capability's default is '$theirs'" >&2; exit 1; }
echo "ok: actions/run and the emulator capability agree on API $theirs"
