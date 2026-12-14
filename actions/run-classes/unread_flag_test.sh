#!/usr/bin/env bash
# Proves unread_flag.sh offline: [] is unread=true; any array with classes is unread=false.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

# flag <classes> <expected line>
flag() {
  local out
  out="$(CLASSES="$1" bash "$here/unread_flag.sh")"
  if [ "$out" = "$2" ]; then echo "ok: $1 gives $2"; else echo "FAIL: $1: got \"$out\", expected \"$2\"" >&2; exit 1; fi
}

flag '[]' 'unread=true'
flag '["base","portability"]' 'unread=false'
flag '["base","portability","pair-wise","ahead"]' 'unread=false'

echo "unread_flag_test: all cases pass"
