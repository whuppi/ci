# shellcheck shell=bash
# A phone beside a virtual machine runs as the machine's user (tool/ci/close_host.sh),
# with an adb server of its own, so its shell reaches no more of the runner than the
# machine does. Sourced by the scripts of this folder, by the machine's boot, which
# opens the ports below to that user, and by the machine's row. With PHONE_USER empty
# a phone runs as the caller, as it does with no machine beside it. A caller of
# as_phone has sourced capability_lib.sh and android_emulator_limits.sh.
: "${PHONE_ADB_PORT:=5038}"    # the phone's adb server; 5037 stays the runner's own
: "${PHONE_PAGE_PORT:=5039}"   # the page of the browser's proof, which the phone reaches by adb reverse
: "${PHONE_DEVICE_PORT:=5555}" # the phone's adbd, which the machine's adb connects to
phone_home="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/phone-home"
phone_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../tool/ci"

# The ports of the runner that the machine's user may open, split at spaces.
phone_host_ports() { echo "$PHONE_DEVICE_PORT $PHONE_ADB_PORT $PHONE_PAGE_PORT"; }

# What the row of a machine with a phone exports: the runner's own adb clients then
# talk to the phone's server, and read its log. The socket names 127.0.0.1 and not
# localhost, so adb takes the server for one on another machine and never starts one
# itself: the phone's shell and the machine can end the phone's server (host:kill), and a
# server the runner then started on that port would connect anywhere they told it to.
# A server it was made to start all the same (one of another version answers, faked by
# code that broke out to that user) cannot listen: adb listens on no named host but
# localhost (socket_spec.cpp, socket_spec_listen).
phone_beside_machine() {
  export PHONE_USER=ci-guest ANDROID_ADB_SERVER_PORT="$PHONE_ADB_PORT" ANDROID_ADB_LOG_PATH="$phone_home/adb.log"
  export ADB_SERVER_SOCKET="tcp:127.0.0.1:$PHONE_ADB_PORT"
}

# The user's home, with the runner's adb key and console token, so the runner's and
# the machine's adb and `adb emu` are trusted by this phone, and the AVD the runner
# made, which the emulator writes.
phone_prepare() {
  if [ ! -d "$phone_home/.android" ]; then
    mkdir -p "$HOME/.android" "$phone_home/.android"
    [ -f "$HOME/.android/adbkey" ] ||
      bounded "$ANDROID_EMULATOR_ADB_LIMIT" "$ANDROID_HOME/platform-tools/adb" keygen "$HOME/.android/adbkey"
    [ -f "$HOME/.emulator_console_auth_token" ] ||
      od -An -N12 -tx1 /dev/urandom | tr -d ' \n' > "$HOME/.emulator_console_auth_token"
    cp "$HOME/.android/adbkey" "$HOME/.android/adbkey.pub" "$phone_home/.android/"
    cp "$HOME/.emulator_console_auth_token" "$phone_home/"
    sudo chown -R "$PHONE_USER:$PHONE_USER" "$phone_home"
    bash "$phone_lib/grant_access.sh" "$PHONE_USER" --write "$phone_home"
  fi
  local avd="${ANDROID_AVD_HOME:-$HOME/.android/avd}"
  [ -d "$avd" ] || return 0  # passes: the adb server starts before the AVD is made
  bash "$phone_lib/grant_access.sh" "$PHONE_USER" --write "$avd"
  sudo setfacl -R -m "u:$PHONE_USER:rwX" -m "d:u:$PHONE_USER:rwX" -m "d:u:$(id -un):rwX" "$avd"
}

# as_phone <command…>: runs it as the phone's user, in that user's home.
as_phone() {
  phone_prepare
  sudo setpriv --reuid="$(id -u "$PHONE_USER")" --regid="$(id -g "$PHONE_USER")" --init-groups -- \
    env -u ADB_SERVER_SOCKET HOME="$phone_home" ANDROID_AVD_HOME="${ANDROID_AVD_HOME:-$HOME/.android/avd}" \
    ANDROID_HOME="$ANDROID_HOME" ANDROID_SDK_ROOT="$ANDROID_HOME" \
    ANDROID_ADB_SERVER_PORT="$ANDROID_ADB_SERVER_PORT" ANDROID_ADB_LOG_PATH="$ANDROID_ADB_LOG_PATH" "$@"
}

# phone_kill <pid>: ends an emulator that `emu kill` did not end. Under another user
# the pid is the shell before sudo, so the emulator is ended by its words too.
phone_kill() {
  kill -9 "$1" 2>/dev/null || true  # passes: it has ended already
  [ -z "${PHONE_USER:-}" ] || sudo -n pkill -9 -u "$PHONE_USER" -f -- '-avd test' || true  # passes: none is left
}
