# shellcheck shell=bash
# Probe only, sourced by the patched emulator.sh, whose adb_, adb_out, log and clock it uses.
#   probe_slow     as soon as the phone's shell answers: adb as root, a larger log buffer,
#                  ro.hw_timeout_multiplier (PROBE_MULT, 0 for a copy without one), and the
#                  framework started again, since a zygote that is up has read it already
#   probe_report   what ended or nearly ended system_server, and what the phone has

probe_say() { echo "probe: $(date -u +%H:%M:%S) $*"; }

probe_shell_answers() { # <seconds>
  local end=$((SECONDS + $1))
  until [ "$(adb_out shell echo yes 2>/dev/null | tr -d '\r')" = yes ]; do
    [ "$SECONDS" -lt "$end" ] || return 1
    sleep 5
  done
}

probe_slow() {
  # It restarts Android's framework and changes a phone: on a runner only.
  [ "${GITHUB_ACTIONS:-}" = true ] || { echo "probe: refusing to run outside a GitHub runner (GITHUB_ACTIONS)" >&2; exit 1; }
  local t=$SECONDS
  probe_shell_answers 1500 || { probe_say "no shell answered in 1500 s"; return 0; }
  probe_say "a shell answered $((SECONDS - t)) s after the start"
  probe_say "adb root: $(adb_out root 2>&1 | tr '\n' ' ')"
  probe_shell_answers 600 || probe_say "no shell after adb root"
  adb_ logcat -b all -G 16M > /dev/null 2>&1 || probe_say "the log buffer was not made larger"
  probe_say "at the setprop, zygote is [$(adb_out shell getprop init.svc.zygote 2>/dev/null | tr -d '\r')]"
  local mult="__MULT__"
  if [ "$mult" != 0 ]; then
    adb_ shell setprop ro.hw_timeout_multiplier "$mult" || probe_say "setprop failed"
  fi
  probe_say "ro.hw_timeout_multiplier=[$(adb_out shell getprop ro.hw_timeout_multiplier 2>/dev/null | tr -d '\r')]"
  # Both copies restart the framework, so that the multiplier is the only difference.
  adb_ shell 'stop; setprop sys.boot_completed 0; start' || probe_say "the framework was not started again"
  probe_say "the framework was started again, $((SECONDS - t)) s after the start"
}

probe_report() {
  local out=test-results/android-probe-logcat.log
  mkdir -p test-results
  adb_out logcat -b all -d > "$out" 2>&1 || probe_say "logcat was not read"
  probe_say "api=[$(adb_out shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r')] processors=[$(adb_out shell nproc 2>/dev/null | tr -d '\r')] ro.hw_timeout_multiplier=[$(adb_out shell getprop ro.hw_timeout_multiplier 2>/dev/null | tr -d '\r')]"
  probe_say "log lines $(grep -a -c . "$out"), from $(grep -a -m1 -o '^[0-9-]* [0-9:]*' "$out")"
  probe_say "Blocked in handler $(grep -a -c 'watchdog: Blocked in handler' "$out"), WATCHDOG KILLING $(grep -a -c 'WATCHDOG KILLING' "$out"), zygote exit after system_server $(grep -a -c 'Exit zygote because system server' "$out"), system_server am_crash $(grep -a -c 'am_crash: \[[0-9]*,0,system_server' "$out"), ANRs $(grep -a -c 'ANR in ' "$out")"
}
