#!/usr/bin/env bash
# Proves phone_user.sh offline, on stubs of sudo, id and setfacl that write their
# words down: the ports, what the machine's row exports, that a command runs as the
# phone's user with a home that holds the runner's adb key, that the AVD is granted,
# and that an emulator that does not end is ended by its words too.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin" "$dir/home/.android/avd" "$dir/sdk/platform-tools" "$dir/run"
printf 'key' > "$dir/home/.android/adbkey"
printf 'pub' > "$dir/home/.android/adbkey.pub"
cat > "$dir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
echo "sudo $*" >> "$CALLS"
STUB
printf '#!/usr/bin/env bash\ncase "$1" in -un) echo runner ;; *) echo 997 ;; esac\n' > "$dir/bin/id"
chmod +x "$dir/bin/sudo" "$dir/bin/id"

# run <bash words>: them, with phone_user.sh sourced.
run() {
  : > "$dir/calls"
  env -i PATH="$dir/bin:$PATH" CALLS="$dir/calls" HOME="$dir/home" RUNNER_TEMP="$dir/run" ANDROID_HOME="$dir/sdk" \
    bash -c "source '$here/phone_user.sh'; $1" > "$dir/out" 2>&1 || fail "failed: $(cat "$dir/out")"
}
has() { grep -F -- "$1" "$dir/calls" > /dev/null || { cat "$dir/calls" >&2; fail "no call: $1"; }; }

run 'phone_host_ports'
[ "$(cat "$dir/out")" = "5555 5038 5039" ] || fail "the ports: $(cat "$dir/out")"
ok "the machine's user is given the phone's adbd, its adb server and the page"

run 'phone_beside_machine; echo "$PHONE_USER $ANDROID_ADB_SERVER_PORT $ANDROID_ADB_LOG_PATH $ADB_SERVER_SOCKET"'
[ "$(cat "$dir/out")" = "ci-guest 5038 $dir/run/phone-home/adb.log tcp:127.0.0.1:5038" ] || fail "the row's exports: $(cat "$dir/out")"
ok "the row of a machine with a phone exports the user, the server's port and its log"

run 'phone_beside_machine; as_phone /sdk/emulator -avd test'
has "sudo setpriv --reuid=997 --regid=997 --init-groups -- env -u ADB_SERVER_SOCKET HOME=$dir/run/phone-home ANDROID_AVD_HOME=$dir/home/.android/avd"
has "ANDROID_ADB_SERVER_PORT=5038 ANDROID_ADB_LOG_PATH=$dir/run/phone-home/adb.log /sdk/emulator -avd test"
has "sudo chown -R ci-guest:ci-guest $dir/run/phone-home"
has "-m u:ci-guest:rwX -m d:u:ci-guest:rwX -m d:u:runner:rwX $dir/home/.android/avd"
[ "$(cat "$dir/run/phone-home/.android/adbkey")" = key ] || fail "the runner's adb key is not in the phone's home"
[ -s "$dir/home/.emulator_console_auth_token" ] || fail "no console token was made"
cmp -s "$dir/home/.emulator_console_auth_token" "$dir/run/phone-home/.emulator_console_auth_token" || fail "the token differs"
ok "a command runs as the phone's user, with the runner's key and token, on a granted AVD"

rm -rf "${dir:?}/run/phone-home" "${dir:?}/home/.android/adbkey" "${dir:?}/home/.android/adbkey.pub"
printf '#!/usr/bin/env bash\necho made > "$2"\necho made > "$2.pub"\n' > "$dir/sdk/platform-tools/adb"
chmod +x "$dir/sdk/platform-tools/adb"
run "source '$here/android_emulator_limits.sh'; source '$here/../../../tool/ci/capability_lib.sh'; phone_beside_machine; as_phone true"
[ "$(cat "$dir/run/phone-home/.android/adbkey")" = made ] || fail "a runner with no adb key got none for its phone"
ok "a runner with no adb key makes one, which the phone gets"

sleep 30 &
victim=$!
run "phone_beside_machine; phone_kill $victim"
wait "$victim" 2> /dev/null || true  # passes: it was killed
kill -0 "$victim" 2> /dev/null && fail "the pid was not ended"
has "sudo -n pkill -9 -u ci-guest -f -- -avd test"
run "phone_kill 999999"
[ ! -s "$dir/calls" ] || fail "a phone of the caller's own was ended through sudo: $(cat "$dir/calls")"
ok "an emulator that does not end is ended, under another user by its words too"
echo "phone_user_test: all cases pass"
