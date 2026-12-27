# shellcheck shell=bash
# Says whether adb lost its connection to the phone, and keeps the adb server's log of a failed row.
#
# Every adb command, `adb reverse` port and test connection to a phone runs
# inside one connection of the adb server. When that connection ends, they all
# end, and none of them says why. The server's log does: one line with
# `connection terminated` for each end. Sourced by emulator.sh and
# windows_emulator.sh, never run.
#
#   adb_log_mark <event>   remembers where the log ends now, so a report counts
#                          only what came after <event>. The start and the kill
#                          of an emulator end connections too, and those lines
#                          say nothing about the row.
#   adb_log_report         prints how many such lines came after the mark, 0
#                          included, then the lines that matter with their times
#                          (this machine's clock), and copies the whole log to
#                          test-results/android-adb-server.log. A log that is not there
#                          is said to be missing: its count is unknown, not 0.
#                          Call it before the emulator is killed. It always
#                          succeeds, so it never changes a row's result.
#
# The lines that matter: `connection terminated`, `offline`, and `adb starting`,
# which a new server writes. A server that was killed leaves no other sign.
#
# The path is the one adb itself takes (GetLogFilePath in adb_utils.cpp):
# ANDROID_ADB_LOG_PATH, else adb.<user id>.log in TMPDIR or /tmp, and on Windows
# adb.log in the user's temporary folder.
#
# Env: ROW_SCREENS_ARTIFACT, the artifact actions/row uploads test-results/ to.

adb_log_from=0
adb_log_event="the start of the log"
adb_log_copy=test-results/android-adb-server.log

adb_log_path() {
  if [ -n "${ANDROID_ADB_LOG_PATH+set}" ]; then
    printf '%s\n' "$ANDROID_ADB_LOG_PATH"
    return 0  # passes: the path adb was given
  fi
  case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) printf '%s\n' "${TMP:-${TEMP:-/tmp}}/adb.log" ;;
    *) printf '%s\n' "${TMPDIR-/tmp}/adb.$(id -u).log" ;;
  esac
}

# The bytes of the log, 0 when there is none.
adb_log_size() {
  local log
  log="$(adb_log_path)"
  if [ -f "$log" ]; then wc -c < "$log" | tr -d ' '; else echo 0; fi
}

adb_log_mark() {
  adb_log_event="$1"
  adb_log_from="$(adb_log_size)"
  rm -f "$adb_log_copy"
}

adb_log_report() {
  local log lines count
  log="$(adb_log_path)"
  if [ ! -r "$log" ]; then
    echo "android-emulator: the adb server's log is missing ($log), so it is unknown whether adb lost the phone"
    return 0  # passes: a report never changes the row's result
  fi
  # A log shorter than the mark is a new file, and all of it is news.
  if [ "$(adb_log_size)" -lt "$adb_log_from" ]; then adb_log_from=0; fi
  lines="$(tail -c "+$((adb_log_from + 1))" "$log" | tr -d '\r' | grep -E 'connection terminated|offline|adb starting' || true)"
  count="$(printf '%s\n' "$lines" | grep -c 'connection terminated' || true)"
  echo "android-emulator: 'connection terminated' lines in the adb server's log after $adb_log_event: $count"
  if [ -n "$lines" ]; then
    echo "::group::the adb server's log: ended connections, offline phones and server starts (the last 50, this machine's clock)"
    printf '%s\n' "$lines" | tail -50
    echo "::endgroup::"
  fi
  if mkdir -p test-results && cp "$log" "$adb_log_copy"; then
    echo "android-emulator: the adb server's whole log is in $adb_log_copy"
    if [ -n "${ROW_SCREENS_ARTIFACT:-}" ]; then
      echo "android-emulator: if the row fails, that log is kept in the artifact $ROW_SCREENS_ARTIFACT of this run"
    fi
  else
    echo "android-emulator: the adb server's log could not be copied from $log" >&2
  fi
  return 0  # passes: a report never changes the row's result
}
