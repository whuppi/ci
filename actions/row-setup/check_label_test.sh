#!/usr/bin/env bash
# Proves check_label.sh offline: uname, sw_vers and xcodebuild are stubs, and the table of
# places is the test's own. Covers: a Mac that is the system of the row's label passes; one
# of another macOS, Xcode or processor is red, naming both; a machine with no Xcode is not
# asked for one, and says so when it is red; a row with no label, a label the table does not
# know and a system that is no Mac are not compared; an Xcode that hangs is red.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
cat > "$dir/places.json" <<'JSON'
{"claimed_os": "macos",
 "labels": {
   "macos-15": {"os": "macos", "version": "15", "xcode": "16", "cpu": "arm64"},
   "macos-15-intel": {"os": "macos", "version": "15", "xcode": "16", "cpu": "x64"},
   "ubuntu-24.04": {"os": "linux", "cpu": "x64"}},
 "machines": {"mac-15": {"xcode": "16.4"}, "mac-15-intel": {"xcode": ""}}}
JSON
printf '#!/bin/sh\ncase "$1" in -s) echo "${SYSTEM:-Darwin}" ;; -m) echo "${CPU:-arm64}" ;; esac\n' > "$dir/bin/uname"
printf '#!/bin/sh\necho "${MACOS:-15.7.7}"\n' > "$dir/bin/sw_vers"
cat > "$dir/bin/xcodebuild" <<'STUB'
#!/bin/sh
echo asked >> "$ASKED"
sleep "${XCODE_SLEEP:-0}"
[ -z "${XCODE_FAILS:-}" ] || { echo "xcodebuild: error: no Xcode" >&2; exit 1; }
printf 'Xcode %s\nBuild version 16F6\n' "${XCODE:-16.4}"
STUB
chmod +x "$dir"/bin/*

# run <expected exit> <text of the output> [VAR=value...]
run() {
  local want="$1" text="$2" got=0
  shift 2
  : > "$dir/asked"
  env -u ROW_LABEL -u ROW_VIRTUAL_MAC PATH="$dir/bin:$PATH" PLACES_FILE="$dir/places.json" ASKED="$dir/asked" "$@" \
    bash "$here/check_label.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want, for: $*"; }
  if [ -n "$text" ]; then grep -F -- "$text" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "the output lacks '$text' for: $*"; }; fi
}

run 0 "is the system of macos-15 (macOS 15, Xcode 16, arm64)" ROW_LABEL=macos-15
ok "a Mac that is the system of the label passes, majors alone compared"
run 1 "the row claims the system of macos-15 (macOS 15, Xcode 16, arm64), and this machine is macOS 26, Xcode 16, arm64" ROW_LABEL=macos-15 MACOS=26.6.2
run 1 "this machine is macOS 15, Xcode 27, arm64" ROW_LABEL=macos-15 XCODE=27.1
run 1 "this machine is macOS 15, Xcode 16, x64" ROW_LABEL=macos-15 CPU=x86_64
run 1 "gives no Xcode: xcodebuild: error: no Xcode" ROW_LABEL=macos-15 XCODE_FAILS=1
ok "another macOS, Xcode or processor, and no Xcode at all, are red and name both"
run 0 "the machine mac-15-intel is the system of macos-15-intel (macOS 15, x64; it has no Xcode)" ROW_LABEL=macos-15-intel ROW_VIRTUAL_MAC=mac-15-intel CPU=x86_64 XCODE_FAILS=1
[ ! -s "$dir/asked" ] || fail "a machine with no Xcode was asked for one"
run 1 "and the machine mac-15-intel is macOS 26, x64; it has no Xcode" ROW_LABEL=macos-15-intel ROW_VIRTUAL_MAC=mac-15-intel CPU=x86_64 MACOS=26.0
ok "a machine with no Xcode is not asked for one, and says so when it is red"
run 1 "the machine mac-15 is macOS 26" ROW_LABEL=macos-15 ROW_VIRTUAL_MAC=mac-15 MACOS=26.1
[ -s "$dir/asked" ] || fail "a machine with an Xcode was not asked for it"
ok "a machine with an Xcode is compared with it"
run 0 "" 
run 0 "" ROW_LABEL=macos-99 MACOS=26.0
run 0 "" ROW_LABEL=ubuntu-24.04 MACOS=26.0
run 0 "" ROW_LABEL=macos-15 SYSTEM=Linux MACOS=26.0
[ ! -s "$dir/out" ] || fail "a system that is no Mac got a line"
ok "no label, a label the table does not know, one of another system and a system that is no Mac are not compared"
run 1 "gives no Xcode" ROW_LABEL=macos-15 XCODE_SLEEP=30 ROW_SETUP_XCODE_LIMIT=1
ok "an Xcode that hangs is red at its limit"
echo "check_label_test: all cases pass"
