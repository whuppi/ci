#!/usr/bin/env bash
# Tests: check_x86sim_key.sh x86sim_runtimes.sh
# Proves check_x86sim_key.sh offline. Cases: a row without the key passes silently; a row
# with the iOS keys on a Linux X64 runner passes for each runtime x86Sim boots; a key that
# is no switch, no ios-simulator, macos-vm, linux-vm, a Mac, Windows, ARM64 and every other
# runtime are each refused by name.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# check <expected exit> <text the output holds> [VAR=value...]
check() {
  local want="$1" text="$2" got=0
  shift 2
  env -i PATH="$PATH" RUNNER_OS=Linux RUNNER_ARCH=X64 ROW_X86SIM=true ROW_IOS_SIMULATOR=true "$@" \
    bash "$here/check_x86sim_key.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want, for $*"; }
  [ -z "$text" ] || grep -F -- "$text" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "output for $* lacks: $text"; }
}

check 0 "" ROW_X86SIM=false
[ ! -s "$dir/out" ] || fail "a row without the key said something"
check 0 "" ROW_X86SIM=
ok "a row that does not ask for x86Sim passes"

check 0 "iOS 27.2 on x86Sim, not Apple's simulator on a Mac"
check 0 "iOS 27.2 on x86Sim" ROW_IOS_SIMULATOR_RUNTIME=newest
check 0 "iOS 27.0 on x86Sim" ROW_IOS_SIMULATOR_RUNTIME=27.0
check 0 "iOS 26.5 on x86Sim" ROW_IOS_SIMULATOR_RUNTIME=26.5
check 0 "iOS 26.3.1 on x86Sim" ROW_IOS_SIMULATOR_RUNTIME=26.3.1
ok "the iOS keys on a Linux X64 runner pass, for each runtime"

check 1 "the row's x86sim is true or false, got 'yes'" ROW_X86SIM=yes
check 1 "the row has no such key" ROW_IOS_SIMULATOR=false
check 1 "the row has no such key" ROW_IOS_SIMULATOR=
check 1 "x86sim does not run beside macos-vm" ROW_MACOS_VM=arm64
check 1 "x86sim does not run inside linux-vm" ROW_LINUX_VM=ubuntu-20.04
ok "a key that is no switch, a row with no iOS phone and a row with a machine are refused"

check 1 "this one is macOS ARM64" RUNNER_OS=macOS RUNNER_ARCH=ARM64
check 1 "this one is Windows X64" RUNNER_OS=Windows
check 1 "this one is Linux ARM64" RUNNER_ARCH=ARM64
ok "a runner that is not Linux X64 is refused"

for version in 26.2 15.4 15.5; do
  check 1 "iOS $version crashes at boot on x86Sim" ROW_IOS_SIMULATOR_RUNTIME="$version"
done
for version in 26.4 26.0 18.6 28.0 27 27. 27.x latest; do
  check 1 "runtime '$version' is not accepted; accepted: newest (27.2), 27.x, 26.5, 26.3.1" ROW_IOS_SIMULATOR_RUNTIME="$version"
done
ok "26.2, 15.4 and 15.5 are named as crashing, any other version gets the list"
echo "check_x86sim_key_test: all cases pass"
