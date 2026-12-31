#!/usr/bin/env bash
# Proves the key check of guest_macos_setup.sh offline: --check passes the keys the guest
# serves, names the caches it leaves out, and refuses every other key by its name.
# A row with every key of the real tool/row_keys.txt at its default must pass, so a new
# key that is on by default and that the script does not know shows here.
# Run by `make test-tools`.
set -euo pipefail

real="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$real/../../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The script runs in a copy of its tree with the real key list. A list from before the
# one key `cache` still has the keys that it replaced, and is read without them.
here="$dir/actions/capabilities/macos-vm"
mkdir -p "$here" "$dir/tool/ci"
cp "$real/guest_macos_setup.sh" "$here/"
cp "$root/tool/ci/capability_lib.sh" "$root/tool/ci/wait_lib.sh" "$dir/tool/ci/"
keys="$dir/tool/row_keys.txt"
if grep -E '^[+]?cache([[:space:]]|$)' "$root/tool/row_keys.txt" > /dev/null; then
  cp "$root/tool/row_keys.txt" "$keys"
else
  grep -vE '^[+]?(cache-save|cache-backend|rust-cache|rust-cache-save|rust-ghcr-target|rust-engine-key|rust-engine-glob|rust-vendor-root|artifact-cache-save|registry-cache-fresh|registry-cache-missing|pods-cache.*|stage-key)([[:space:]]|$)' \
    "$root/tool/row_keys.txt" > "$keys"
  printf '+cache\tauto\n' >> "$keys"
fi
# No key of this shell's environment reaches the script.
for name in ${!ROW_@}; do unset "$name"; done

# check <expected exit> <text of the output> [VAR=value...]
check() {
  local want="$1" text="$2" got=0 out
  shift 2
  out="$(env "$@" bash "$here/guest_macos_setup.sh" --check 2>&1)" || got=$?
  [ "$got" = "$want" ] || fail "exit $got, expected $want, for $*: $out"
  case "$out" in *"$text"*) ;; *) fail "the output for $* lacks '$text': $out" ;; esac
}

check 0 "builds from nothing: cache" ROW_MAKE=probe
ok "every key of the real list at its default passes, and the one cache key is named in a line"
defaults=(ROW_MAKE=probe)
while IFS=$'\t' read -r key default; do
  case "$key" in "" | "#"* | make) continue ;; esac
  defaults+=("ROW_$(printf '%s' "${key#+}" | tr 'a-z-' 'A-Z_')=$default")
done < "$keys"
check 0 "" "${defaults[@]}"
ok "the same row passes with every key written out, as actions/row-setup gives them"
check 0 "" ROW_MACHINE=vm ROW_PAIR=x ROW_MACOS_VM=arm64
printf 'machine\npair\nmacos-vm\n' >> "$keys"
check 0 "" ROW_MACHINE=vm ROW_PAIR=x ROW_MACOS_VM=arm64
ok "the keys that choose the machine pass"
printf 'new-key\ton\n' >> "$keys"
check 1 "do not work inside the macOS machine: new-key" ROW_MAKE=probe
check 0 "" ROW_NEW_KEY=false
ok "a new key that is on by default is refused by name until the script knows it"
grep -v '^new-key' "$keys" > "$keys.part"
mv "$keys.part" "$keys"
check 0 "" ROW_FVM_FLOOR=true ROW_JAVA=true ROW_CHROME=115 ROW_FIREFOX=true ROW_SAFARI=true ROW_FAT_VOLUME=fat ROW_IOS_SIMULATOR=true
ok "the keys the guest serves pass"
check 0 "" ROW_ANDROID_EMULATOR=true ROW_HW_ACCEL=true ROW_API_LEVEL=30 ROW_ANDROID_EMULATOR_IMAGE=google_apis ROW_ANDROID_EMULATOR_FIREFOX=true
ok "the keys of a phone, which the host serves, pass"
check 0 "gradle-cache" ROW_GRADLE_CACHE=true
check 0 "artifact-cache" ROW_ARTIFACT_CACHE=true ROW_REGISTRY_CACHE=pana
ok "a cache is named in a line and passes"
check 1 "do not work inside the macOS machine: headless-display" ROW_HEADLESS_DISPLAY=true
check 1 "linux-vm" ROW_LINUX_VM=ubuntu-20.04
ok "a key the guest cannot serve is refused by name"
check 0 "" ROW_HEADLESS_DISPLAY=false ROW_ANDROID_EMULATOR=false
ok "a key that says false is not asked for"
echo "guest_macos_setup_test: all cases pass"
