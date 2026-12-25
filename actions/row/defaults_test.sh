#!/usr/bin/env bash
# Tests: tool/ci/resolve_row.sh
# Two pins on defaults. Offline.
#
# 1. actions/row-run repeats the android-emulator capability's default API level,
#    since an empty `with:` value does not fall back to an input's default.
#    This fails when the two numbers differ.
# 2. The defaults of tool/row_keys.txt equal the table below, so a default
#    cannot change without this test changing with it and a package's CI does
#    not change silently. An empty row is resolved with the real keys file and
#    compared with the table, key by key.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
theirs="$(awk '/^  api-level:/{f=1} f && /default:/{gsub(/[^0-9]/,""); print; exit}' "$ROOT/actions/capabilities/android-emulator/action.yml")"
ours="$(grep -o "steps.row.outputs.api-level || '[0-9]*'" "$ROOT/actions/row-run/action.yml" | grep -o "[0-9][0-9]*" | sort -u)"
[ -n "$theirs" ] || { echo "FAIL: no default api-level found in the capability" >&2; exit 1; }
[ "$ours" = "$theirs" ] || { echo "FAIL: actions/row-run falls back to API '$ours', the capability's default is '$theirs'" >&2; exit 1; }
echo "ok: actions/row-run and the emulator capability agree on API $theirs"

# <key> <TAB> <default>; make is the make target and args the make arguments.
# A key listed with nothing after the tab has an empty default.
pinned="$(cat <<'TABLE'
make	
args	
timeout_minutes	
hung	
unread	drop
api-level	
free-disk-space	false
fvm	true
fvm-floor	false
java	false
chrome	false
firefox	false
safari	false
headless-display	false
linux-packages	
hw-accel	false
fat-volume	
linux-vm	
gradle-cache	false
xcode-cache	false
xcode-cache-target	
xcode-key-extra	
pods-cache	false
pods-cache-target	ios
pods-cache-fresh	false
stage-key	
android-emulator	false
android-emulator-image	
android-emulator-firefox	false
android-emulator-reconcile	true
report-json	test-results/int-android.json
cache-save	true
cache-backend	gha
ios-simulator	false
ios-simulator-model	iPhone 16
ios-simulator-runtime	
rust	false
rust-vendor-paths	
rust-vendor-root	vendor
rust-engine-glob	
rust-target-dir-file	
rust-targets	
rust-cache	true
rust-cache-key	
rust-engine-key	
rust-ghcr-target	false
rust-cache-save	true
artifact-cache	false
artifact-cache-name	artifact-cache
artifact-cache-paths	
artifact-cache-ready-files	
artifact-cache-key-paths	
artifact-cache-key-files	
artifact-cache-make	
artifact-cache-save	true
registry-cache	
registry-cache-path	
registry-cache-fresh	false
registry-cache-missing	false
TABLE
)"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
: > "$work/out"
env -i PATH="$PATH" INPUTS_ROW='' INPUTS_ROW_EXTRA_KEYS='' GITHUB_OUTPUT="$work/out" \
  bash "$ROOT/tool/ci/resolve_row.sh" "$ROOT/tool/row_keys.txt"

count=0
while IFS=$'\t' read -r key want; do
  line="$(grep -E "^${key}[=<]" "$work/out" || true)"
  if [ "$line" != "$key=$want" ]; then
    echo "FAIL: $key is '${line#*=}', its input defaulted to '$want'" >&2
    exit 1
  fi
  count=$((count + 1))
done <<< "$pinned"

# A key the table lacks has no pinned input behind it.
pinned_keys="$(cut -f1 <<< "$pinned")"
listed_keys="$(awk '/^# Read keys/{f=1;next} f && !/^#/ && NF{sub(/^\+/, "", $1); print $1}' "$ROOT/tool/row_keys.txt")"
extra="$(comm -13 <(sort <<< "$pinned_keys") <(sort <<< "$listed_keys"))"
if [ -n "$extra" ]; then
  echo "FAIL: read keys with no pinned default: $(echo "$extra" | tr '\n' ' ')" >&2
  exit 1
fi
echo "ok: $count defaults of tool/row_keys.txt equal the table"
echo "defaults_test: all cases pass"
