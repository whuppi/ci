#!/usr/bin/env bash
# Proves check_hw_accel.sh offline, with a file for the kvm device.
#
# The check decides one thing: a Linux machine has a kvm device the user can
# read and write; the other systems have nothing to ask. Covers: a readable and
# writable device passes; no device fails and says so; a device that cannot be
# read fails; a device that cannot be written fails; macOS and Windows pass
# without a device; a system that is not known fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'chmod 600 "$dir"/kvm* 2>/dev/null || true; rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# run <system> <device>: sets $status; output in $dir/out, $dir/err.
run() {
  status=0
  HW_ACCEL_UNAME="$1" HW_ACCEL_KVM="$2" bash "$here/check_hw_accel.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

# Permissions do not stop root, so the two cases that rest on them are skipped.
as_root=false
[ "$(id -u)" != 0 ] || as_root=true

: > "$dir/kvm"
chmod 600 "$dir/kvm"
run Linux "$dir/kvm"
[ "$status" = 0 ] || fail "a usable device exited $status: $(cat "$dir/err")"
grep -F "is readable and writable" "$dir/out" > /dev/null || fail "no word of the device: $(cat "$dir/out")"
ok "a readable and writable device passes"

run Linux "$dir/none"
[ "$status" = 1 ] || fail "no device exited $status, expected 1"
grep -F "::error::hw-accel: wanted $dir/none, found none" "$dir/err" > /dev/null || fail "the error does not say there is no device: $(cat "$dir/err")"
ok "no device fails and says so"

if [ "$as_root" = false ]; then
  : > "$dir/kvm-no-read"
  chmod 200 "$dir/kvm-no-read"
  run Linux "$dir/kvm-no-read"
  [ "$status" = 1 ] || fail "an unreadable device exited $status, expected 1"
  grep -F "readable, found it is not" "$dir/err" > /dev/null || fail "the error does not say the device is unreadable: $(cat "$dir/err")"
  ok "a device that cannot be read fails"

  : > "$dir/kvm-no-write"
  chmod 400 "$dir/kvm-no-write"
  run Linux "$dir/kvm-no-write"
  [ "$status" = 1 ] || fail "a read-only device exited $status, expected 1"
  grep -F "writable, found it is not" "$dir/err" > /dev/null || fail "the error does not say the device is read-only: $(cat "$dir/err")"
  ok "a device that cannot be written fails"
else
  echo "skip: the permission cases need a user that is not root"
fi

run Darwin "$dir/none"
[ "$status" = 0 ] || fail "macOS exited $status: $(cat "$dir/err")"
grep -F "Hypervisor.framework" "$dir/out" > /dev/null || fail "macOS gives no note: $(cat "$dir/out")"
run MINGW64_NT-10.0 "$dir/none"
[ "$status" = 0 ] || fail "Windows exited $status: $(cat "$dir/err")"
grep -F "WHPX" "$dir/out" > /dev/null || fail "Windows gives no note: $(cat "$dir/out")"
ok "macOS and Windows pass without a device, with a note"

run Plan9 "$dir/kvm"
[ "$status" = 1 ] || fail "an unknown system exited $status, expected 1"
grep -F "this system is not known: Plan9" "$dir/err" > /dev/null || fail "the error does not name the system: $(cat "$dir/err")"
ok "a system that is not known fails"

echo "check_hw_accel_test: all cases pass"
