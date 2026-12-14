#!/usr/bin/env bash
# Proves inert_flag.sh offline: [] is inert=true; any array with classes is inert=false.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

# flag <classes> <expected line>
flag() {
  local out
  out="$(CLASSES="$1" bash "$here/inert_flag.sh")"
  if [ "$out" = "$2" ]; then echo "ok: $1 gives $2"; else echo "FAIL: $1: got \"$out\", expected \"$2\"" >&2; exit 1; fi
}

flag '[]' 'inert=true'
flag '["base","portability"]' 'inert=false'
flag '["base","portability","pair-wise","ahead"]' 'inert=false'

echo "inert_flag_test: all cases pass"
