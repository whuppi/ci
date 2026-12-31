#!/usr/bin/env bash
# Proves the key check of guest_macos_setup.sh offline: --check passes the keys the guest
# serves, names the caches it leaves out, and refuses every other key by its name.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# check <expected exit> <text of the output> [VAR=value...]
check() {
  local want="$1" text="$2" got=0 out
  shift 2
  out="$(env "$@" bash "$here/guest_macos_setup.sh" --check 2>&1)" || got=$?
  [ "$got" = "$want" ] || fail "exit $got, expected $want, for $*: $out"
  case "$out" in *"$text"*) ;; *) fail "the output for $* lacks '$text': $out" ;; esac
}

check 0 "" ROW_MAKE=probe
ok "a row with the default keys passes"
check 0 "" ROW_FVM_FLOOR=true ROW_JAVA=true ROW_CHROME=115 ROW_FIREFOX=true ROW_SAFARI=true ROW_FAT_VOLUME=fat ROW_IOS_SIMULATOR=true
ok "the keys the guest serves pass"
check 0 "builds from nothing: gradle-cache" ROW_GRADLE_CACHE=true
check 0 "artifact-cache" ROW_ARTIFACT_CACHE=true ROW_REGISTRY_CACHE=pana
ok "a cache is named in a line and passes"
check 1 "do not work inside the macOS machine: android-emulator" ROW_ANDROID_EMULATOR=true
check 1 "headless-display" ROW_HEADLESS_DISPLAY=true
check 1 "linux-vm" ROW_LINUX_VM=ubuntu-20.04
ok "a key the guest cannot serve is refused by name"
check 0 "" ROW_HEADLESS_DISPLAY=false ROW_ANDROID_EMULATOR=false
ok "a key that says false is not asked for"
echo "guest_macos_setup_test: all cases pass"
