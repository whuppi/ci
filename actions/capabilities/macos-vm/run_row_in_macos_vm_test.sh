#!/usr/bin/env bash
# Tests: run_row_in_macos_vm.sh run_target_in_macos_vm.sh guest_phone.sh
# Proves run_row_in_macos_vm.sh offline: a stub of ssh stands in for the guest. The
# row's exit code is passed on, and a lost connection, a missing exit code, a guest that
# says something else than ssh, a setup that fails or hangs, results that cannot be
# copied and a key the guest cannot serve are all red. A row with a phone runs its target as
# the command of a stub of emulator.sh, and the guest's side of the phone is run by itself
# with a stub of adb.
# Run by `make test-tools`.
set -euo pipefail

real="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$real/../../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/vm" "$dir/work"

# The scripts run in a copy of their tree with a short key list; the real list is
# guest_macos_setup_test.sh's.
here="$dir/ci/actions/capabilities/macos-vm"
mkdir -p "$here" "$dir/ci/actions/row-run" "$dir/ci/tool/ci"
cp "$real"/*.sh "$here/"
cp "$root/actions/row-run/row_limit.sh" "$dir/ci/actions/row-run/"
mkdir -p "$dir/ci/actions/capabilities/android-emulator"
cp "$root/actions/capabilities/android-emulator/phone_user.sh" "$dir/ci/actions/capabilities/android-emulator/"
cp "$root/tool/ci/capability_lib.sh" "$root/tool/ci/wait_lib.sh" "$root/tool/ci/guard_lib.sh" "$root/tool/ci/guest_output.sh" \
  "$root/tool/ci/take_results.sh" "$root/tool/ci/take_results.py" "$dir/ci/tool/ci/"
printf 'make\nfvm\ttrue\nlinux-packages\nandroid-emulator\tfalse\napi-level\nios-simulator\tfalse\n' > "$dir/ci/tool/row_keys.txt"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/bin/ssh" <<'STUB'
#!/usr/bin/env bash
for last; do :; done
echo "$last" >> "$CALLS"
case "$last" in
  *"-xf -"*) cat > /dev/null ;;
  *-setup.sh) sleep "${SETUP_SLEEP:-0}"; exit "${SETUP_EXIT:-0}" ;;
  "cat /Users/runner/"*.exit) [ -z "${GUEST_SAID:-}" ] || echo "$GUEST_SAID" ;;
  "test -d"*) exit "${RESULTS:-1}" ;;
  *"-cf - ."*)
    [ -n "${RESULTS_TAR:-}" ] || exit 255
    cat "$RESULTS_TAR" ;;
  "bash -l /Users/runner/row-"*)
    echo "::error::a line of the guest"
    exit "${SSH_EXIT:-0}" ;;
esac
STUB
chmod +x "$dir/bin/ssh"
echo 1 > "$dir/vm/pid"
echo 2222 > "$dir/vm/port"
echo "a line of qemu" > "$dir/vm/qemu.log"

# run <expected exit> [VAR=value...]
run() {
  local want="$1" got=0
  shift
  : > "$dir/calls"
  (cd "$dir/work" && env PATH="$dir/bin:$PATH" CALLS="$dir/calls" MACOS_VM_DIR="$dir/vm" ROW_TIMEOUT=5 INPUTS_ENV_FILE="" \
    MACOS_VM_COPY_LIMIT=60 MACOS_VM_RESULTS_LIMIT=20 "$@" bash "$here/run_row_in_macos_vm.sh" probe A=1) > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want"; }
}
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

run 0 GUEST_SAID=0
has "$dir/calls" ".sh probe"
ok "a target that passes is a pass"
awk '/^::stop-commands::/ { w = substr($0, 18); held = 1; next }
  held && $0 == "::" w "::" { held = 0; next }
  /a line of the guest/ { if (held) inside = 1; else outside = 1 }
  END { exit !(inside && !outside) }' "$dir/out" || { cat "$dir/out" >&2; fail "the guest's line is read as a command"; }
ok "the guest's output stands between the stop and its end"
run 7 SSH_EXIT=7 GUEST_SAID=7
ok "the target's exit code is passed on"

[ ! -f "$dir/vm/held" ] || fail "a connection is held for a row with no simulator"
run 0 GUEST_SAID=0 ROW_IOS_SIMULATOR=true
[ -s "$dir/vm/held" ] || fail "no connection is held for a row with a simulator"
ok "a row with a simulator keeps one connection open, and no other row does"

run 1 SSH_EXIT=255
has "$dir/out" "the connection was lost"
ok "a connection lost in the middle of the target is red"
run 1 SSH_EXIT=255 GUEST_SAID=0
ok "a lost connection is red even when the guest says 0"
run 1 SSH_EXIT=0
has "$dir/out" "no exit code"
ok "ssh that ends with 0 and no exit code of the guest is red"
run 1 SSH_EXIT=0 GUEST_SAID=3
ok "ssh that ends with 0 while the guest says 3 is red"

run 1 SETUP_EXIT=1 GUEST_SAID=0
if grep -F ".sh probe" "$dir/calls" > /dev/null; then fail "the target ran after a failed setup"; fi
ok "a failed setup is red, and the target does not run"
run 1 SETUP_SLEEP=30 MACOS_VM_SETUP_LIMIT=1 GUEST_SAID=0
ok "a setup that hangs is red at its limit"
run 1 RESULTS=0 GUEST_SAID=0
has "$dir/out" "could not copy test-results/"
ok "results that cannot be copied back turn a pass red"
mkdir -p "$dir/guest-results"
echo passed > "$dir/guest-results/report.json"
tar -C "$dir/guest-results" -cf "$dir/good.tar" .
run 0 RESULTS=0 GUEST_SAID=0 RESULTS_TAR="$dir/good.tar"
[ "$(cat "$dir/work/test-results/report.json")" = passed ] || fail "the results were not placed"
rm -rf "$dir/work/test-results"
ln -s /etc/hosts "$dir/guest-results/link"
tar -C "$dir/guest-results" -cf "$dir/link.tar" .
run 1 RESULTS=0 GUEST_SAID=0 RESULTS_TAR="$dir/link.tar"
has "$dir/out" "no regular file and no folder"
[ ! -e "$dir/work/test-results" ] || fail "results of an archive with a link were placed"
ok "the results are placed after they are read through, and an archive with a link is refused"
sha=0123456789abcdef0123456789abcdef01234567
run 0 GUEST_SAID=0 ROW_SOURCE_REPOSITORY=stranger/pkg ROW_SOURCE_COMMIT="$sha" ROW_SOURCE_PREPARE="bash ci/tool/ci/self_package.sh ci" ROW_SOURCE_FOLDER=ci
has "$dir/calls" "ROW_UNREAD=drop bash /Users/runner/ci/actions/capabilities/macos-vm/guest_fetch.sh stranger/pkg $sha /Users/runner/work/work ci bash ci/tool/ci/self_package.sh ci"
if grep -F "rm -rf /Users/runner/work/work && mkdir" "$dir/calls" > /dev/null; then fail "the workspace of the runner was sent to the guest"; fi
[ "$(grep -n 'guest_fetch.sh' "$dir/calls" | cut -d: -f1)" -lt "$(grep -n -- '-setup.sh$' "$dir/calls" | cut -d: -f1)" ] || fail "the setup ran before the fetch"
ok "a row with a source fetches it in the guest, by its commit, before the setup, and sends no tree of the runner"

run 1 ROW_LINUX_PACKAGES=jq GUEST_SAID=0
has "$dir/out" "linux-packages"
[ ! -s "$dir/calls" ] || fail "something was sent to the guest before the keys were checked"
ok "a key the guest cannot serve is red by name, before anything is copied"

# --- a row with an Android phone -------------------------------------------

phone="$dir/ci/actions/capabilities/android-emulator"
mkdir -p "$phone" "$dir/sdk/cmdline-tools/16.0/bin" "$dir/home/.android"
: > "$dir/sdk/cmdline-tools/16.0/bin/sdkmanager"
echo key > "$dir/home/.android/adbkey"
echo key > "$dir/home/.android/adbkey.pub"
for name in adb_start emulator_version; do echo "echo '$name' \"\$INPUTS_API_LEVEL\" >> \"\$CALLS\"" > "$phone/$name.sh"; done
cat > "$phone/emulator.sh" <<'STUB'
echo "emulator $1 firefox=$INPUTS_FIREFOX_ANDROID reconcile=$INPUTS_RECONCILE make=$ROW_MAKE user=${PHONE_USER:-} server=${ADB_SERVER_SOCKET:-}" >> "$CALLS"
[ -z "${AT_LIMIT:-}" ] || exit 124
bash -c "$2"
STUB
with_phone=(HOME="$dir/home" ANDROID_HOME="$dir/sdk" ROW_ANDROID_EMULATOR=true ROW_API_LEVEL=34 ROW_ANDROID_EMULATOR_RECONCILE=false)
run 0 GUEST_SAID=0 "${with_phone[@]}"
has "$dir/calls" "emulator_version 34"
has "$dir/calls" "/Users/runner/android-sdk/cmdline-tools/latest"
has "$dir/calls" "mkdir -p ~/.android"
has "$dir/calls" "emulator run firefox=false reconcile=false make=probe"
has "$dir/calls" "make=probe user=ci-guest server=tcp:127.0.0.1:5038"
[ "$(tail -n 1 "$dir/calls" | cut -c1-7)" = "test -d" ] || fail "the results were not looked for last"
grep -n "" "$dir/calls" | awk -F: '/-setup.sh$/ { s = $1 } /emulator run/ { e = $1 } /\.sh probe$/ { t = $1 } END { exit !(s < e && e < t) }' || { cat "$dir/calls" >&2; fail "setup, phone and target ran in another order"; }
ok "a row with a phone sets the guest up, boots the phone on the host, then runs the target in the guest"
run 7 SSH_EXIT=7 GUEST_SAID=7 "${with_phone[@]}"
run 1 SSH_EXIT=255 GUEST_SAID=0 "${with_phone[@]}"
has "$dir/out" "the connection was lost"
ok "with a phone too, the exit code is passed on and a lost connection is red"
run 124 AT_LIMIT=1 "${with_phone[@]}"
has "$dir/calls" "test -d"
ok "a target ended at its limit beside a phone still has its results looked for"

# android-accel: none boots the phone in the guest: nothing of it runs on the host.
rm -f "$dir/vm"/row-*.sh
run 0 GUEST_SAID=0 "${with_phone[@]}" ROW_ANDROID_ACCEL=none
has "$dir/calls" "/Users/runner/android-sdk/cmdline-tools/latest"
if grep -E '^(adb_start|emulator_version|emulator run)|mkdir -p ~/.android' "$dir/calls" > /dev/null; then
  cat "$dir/calls" >&2; fail "a phone of the guest also ran on the host"
fi
script="$(ls "$dir/vm"/row-*[0-9].sh)"
has "$script" "export GUEST_PHONE=true INPUTS_ACCEL=none SNAP_FLAG=-no-snapshot INPUTS_API_LEVEL=34"
has "$script" 'ROW_MAKE=probe ROW_TIMEOUT=5'
has "$script" 'actions/capabilities/android-emulator/emulator.sh" run "$command"'
ok "a row with android-accel: none boots its phone in the guest, and the host starts none"

mkdir -p "$dir/sdk/platform-tools"
cat > "$dir/sdk/platform-tools/adb" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  get-state) echo "${STATE:-device}" ;;
  shell) echo 14 ;;
  *) echo "adb $*" ;;
esac
STUB
chmod +x "$dir/sdk/platform-tools/adb"
ANDROID_HOME="$dir/sdk" ANDROID_SERIAL=10.0.2.2:5555 bash "$here/guest_phone.sh" > "$dir/out" 2>&1 || fail "a phone that answers was refused"
has "$dir/out" "the phone at 10.0.2.2:5555 runs Android 14"
if STATE=offline MACOS_VM_PHONE_LIMIT=1 MACOS_VM_PHONE_PAUSE=0.2 MACOS_VM_ADB_LIMIT=5 ANDROID_HOME="$dir/sdk" ANDROID_SERIAL=10.0.2.2:5555 \
  bash "$here/guest_phone.sh" > "$dir/out" 2>&1; then fail "a phone that is offline was taken"; fi
has "$dir/out" "does not answer the guest"
ok "the guest takes a phone that answers, and is red for one that does not"
echo "run_row_in_macos_vm_test: all cases pass"
