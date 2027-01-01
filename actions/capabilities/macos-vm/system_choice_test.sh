#!/usr/bin/env bash
# Tests: system_choice.sh check_system_key.sh systems.txt
# Proves offline which macOS a row's `macos-vm-system` gets, and what is refused.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$1" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "output lacks: $1"; }; }

# run <script> <expected exit> [VAR=value...]
run() {
  local script="$1" want="$2" got=0
  shift 2
  : > "$dir/result"
  env -i PATH="$PATH" RESULT_FILE="$dir/result" "$@" bash "$here/$script" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "$script: exit $got, expected $want, for: $*"; }
}
result() { grep -x -- "$1" "$dir/result" > /dev/null || { cat "$dir/result" >&2; fail "the result lacks the line: $1"; }; }

run system_choice.sh 0 INPUTS_ARCH=arm64
result "system=macos-golden-gate-xcode:27.2"
result "macos=27"
run system_choice.sh 0 INPUTS_ARCH=arm64 ROW_MACOS_VM_SYSTEM=27
result "system=macos-golden-gate-xcode:27.2"
run system_choice.sh 0 INPUTS_ARCH=arm64 ROW_MACOS_VM_SYSTEM=26
result "system=macos-tahoe-xcode:26.5"
result "macos=26"
run system_choice.sh 0 INPUTS_ARCH=arm64 ROW_MACOS_VM_SYSTEM=15
result "system=macos-sequoia-xcode:16.4"
result "macos=15"
ok "empty is macOS 27, and 26 and 15 are their own images"
for wrong in 25 26.5 2; do
  run system_choice.sh 1 INPUTS_ARCH=arm64 ROW_MACOS_VM_SYSTEM="$wrong"
  has "macos-vm-system is one of: 27 26 15; got '$wrong'"
done
ok "a number that is not in the table is refused with the list"
run system_choice.sh 1 INPUTS_ARCH=x64 ROW_MACOS_VM_SYSTEM=26
has "macos-vm-system is for the arm64 machine"
run system_choice.sh 0 INPUTS_ARCH=x64
result "macos="
ok "the key beside the x64 machine is refused, and x64 without it is held to nothing"
run system_choice.sh 0 INPUTS_ARCH=arm64 INPUTS_SYSTEM=macos-golden-gate-vanilla:27.2
result "system=macos-golden-gate-vanilla:27.2"
result "macos="
run system_choice.sh 1 INPUTS_ARCH=arm64 INPUTS_SYSTEM=macos-golden-gate-vanilla:27.2 ROW_MACOS_VM_SYSTEM=27
has "name one"
ok "an image that a caller names is used as it is, and never beside the key"

run check_system_key.sh 0 RUNNER_OS=Linux ROW_MACOS_VM=arm64 ROW_MACOS_VM_SYSTEM=26
has "macos-tahoe-xcode:26.5"
run check_system_key.sh 0 RUNNER_OS=macOS ROW_MACOS_VM_SYSTEM=26
has "changes nothing on this Mac"
run check_system_key.sh 1 RUNNER_OS=macOS ROW_MACOS_VM_SYSTEM=25
has "one of: 27 26 15"
run check_system_key.sh 1 RUNNER_OS=Linux ROW_MACOS_VM_SYSTEM=26
has "with no macos-vm"
run check_system_key.sh 1 RUNNER_OS=Linux ROW_MACOS_VM=x64 ROW_MACOS_VM_SYSTEM=26
has "for the arm64 machine"
run check_system_key.sh 0 RUNNER_OS=Linux
ok "the row check says what the key does on each runner, and refuses where it can do nothing"

# Every image of the table is pinned by its digest.
while IFS=$'\t' read -r number image; do
  case "$number" in '' | '#'*) continue ;; esac
  pin="CIRRUS_$(printf '%s' "$image" | tr 'a-z' 'A-Z' | tr -c 'A-Z0-9' '_')_DIGEST"
  grep -E "^$pin=\"sha256:[0-9a-f]{64}\"\$" "$root/tool/versions.env" > /dev/null || fail "tool/versions.env pins no $pin"
done < "$here/systems.txt"
ok "each image of the table has its digest in tool/versions.env"
echo "system_choice_test: all cases pass"
