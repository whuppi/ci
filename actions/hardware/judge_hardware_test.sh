#!/usr/bin/env bash
# Proves judge_hardware.sh offline: uname is a stub, a folder stands in for /proc, and
# the table of places is the test's own. Covers: a processor with what the machine needs
# passes; one without it is red and names the machine, the flag and the processor; a row
# that boots a machine by its key is judged by that key's machines; a level is its
# flags; a row with no machine and a system that boots none are not judged. Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin" "$dir/proc"
printf '#!/bin/sh\necho "${SYSTEM:-Linux}"\n' > "$dir/bin/uname"
chmod +x "$dir/bin/uname"
cat > "$dir/places.json" <<'JSON'
{"levels": {"x86-64-v4": ["avx512f", "avx512bw"]},
 "machines": {
   "mac-26": {"keys": {"macos-vm": "arm64"}, "musts": {"has": ["avx2"]}},
   "mac-wide": {"keys": {"macos-vm": "wide"}, "musts": {"has": ["x86-64-v4"]}},
   "mac-15-intel": {"keys": {"macos-vm": "x64"}}}}
JSON
# cpu <flags>
cpu() { printf 'model name\t: Test CPU 1\nflags\t\t: %s\n' "$1" > "$dir/proc/cpuinfo"; }

# run <expected exit> <text of the output> [VAR=value...]
run() {
  local want="$1" text="$2" got=0
  shift 2
  env -u ROW_VIRTUAL_MAC -u ROW_MACOS_VM PATH="$dir/bin:$PATH" PLACES_FILE="$dir/places.json" MACHINE_PROC="$dir/proc" "$@" \
    bash "$here/judge_hardware.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want"; }
  if [ -z "$text" ]; then
    [ ! -s "$dir/out" ] || { cat "$dir/out" >&2; fail "it said something for a runner it does not judge"; }
  else
    grep -F -- "$text" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "no: $text"; }
  fi
}

cpu "fpu avx avx2 bmi1"
run 0 "the machine mac-26 needs has=avx2: met" ROW_VIRTUAL_MAC=mac-26 ROW_MACOS_VM=arm64
ok "a processor with what the machine needs passes"
run 0 "the machine macos-vm arm64 needs has=avx2: met" ROW_MACOS_VM=arm64
ok "a row that boots a machine by its key is judged by that key's machines"
cpu "fpu avx bmi1"
run 1 "the machine mac-26 needs has=avx2: not met; this runner is Test CPU 1" ROW_VIRTUAL_MAC=mac-26
ok "a processor without it is red, and the machine, the flag and the processor are named"
run 1 "needs has=avx2: not met" ROW_MACOS_VM=arm64
cpu "fpu avx2 avx512f"
run 1 "the machine mac-wide needs has=avx512bw: not met" ROW_VIRTUAL_MAC=mac-wide
ok "a level is its flags"
run 0 "" ROW_VIRTUAL_MAC=mac-15-intel ROW_MACOS_VM=x64
run 0 "" ROW_MACOS_VM=
run 0 "" SYSTEM=Darwin ROW_VIRTUAL_MAC=mac-26
ok "a machine that needs nothing, a row with no machine and a Mac are not judged"
echo "judge_hardware_test: all cases pass"
