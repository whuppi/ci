# shellcheck shell=bash
# Boots a simulator and waits until it is ready, with one new device when the first one fails.
#
# Sourced by name_device.sh and boot_runtimes.sh, which source ios_simulator_limits.sh,
# capability_lib.sh and mac_load.sh first and set BOUNDED_SUBJECT.
#
#   boot_device <name> <udid> <folder>
#       Runs `simctl bootstatus -b`, which boots the device when it is not booted, shows
#       what it says, and waits for it. <name> starts each message: the version, or the
#       device. <folder> takes its log. It leaves the device that is up in `booted_udid`,
#       and a device that was made and did not boot too, so that the caller removes it.
#
#       bootstatus ends its answer with a terminal status. Any but Finished is a boot
#       that failed by itself, in Apple's simulator and before any command of ours: the
#       device is deleted, a new one of the same type, runtime and name is made and
#       booted, and a warning says so and why, so that a runtime that fails often is
#       seen. What the failed device says of itself is kept first (keep_account).
#       A boot that says nothing new for IOS_SIMULATOR_STILL_LIMIT hangs, and is
#       such a failure too. A second failure fails. Nothing else gets a second device: a
#       slow boot that reaches IOS_SIMULATOR_BOOT_LIMIT would take that time twice.
#
#       One failure can be no failure (booted_despite): a terminal "Data Migration
#       Failed" on a device that is booted, whose migration's plugins all succeeded, and
#       on which Safari then shows a page. The simulator saves such a migration as failed
#       on some device types, and a new device of the type fails the same way. The page
#       decides: without one the device is a failed one like any other.
#
#       After Finished the process must exit within IOS_SIMULATOR_COMMAND_LIMIT, or it is
#       ended there. Returns 1 after an error line that names the status or the limit; at
#       the limit the booted devices and the load of the Mac follow.
#
#       A device that has booted may stand on its lock screen, and then opens no app:
#       `simctl openurl` answers "Unable to launch" (error 115) for as long as it is asked.
#       iOS 18.0 did on every first boot in a virtual Mac, and 18.1 after a slow one; no
#       preference written before the boot stopped it, and a second boot of the same device
#       ended it. So SpringBoard is asked, and a device still locked after
#       IOS_SIMULATOR_UNLOCK_LIMIT is booted once more. Still locked fails. A device that
#       does not answer the question is warned of as not checked.

# terminal_status <log>: prints bootstatus's terminal status line and the text
# that follows it, tab separated, when the log holds an isTerminal=YES status.
# Returns 1 when no terminal status has been printed yet.
terminal_status() {
  local line text
  line="$(grep -m1 'isTerminal=YES' "$1" || true)"
  [ -n "$line" ] || return 1
  text="$(awk 'found { s = $0; sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); if (s != "") { print s; exit } } /isTerminal=YES/ { found = 1 }' "$1")"
  printf '%s\t%s\n' "$line" "$text"
}

# stop_tree <pid>: ends a process and everything it started, as bounded does.
stop_tree() {
  local all p
  all="$(_bounded_tree "$1")"
  for p in $all; do kill "$p" 2>/dev/null || true; done
  _bounded_gone "$all" "$(clock_at "$_BOUNDED_GRACE")"
  for p in $all; do
    if kill -0 "$p" 2>/dev/null; then kill -9 "$p" 2>/dev/null || true; fi
  done
}

# bootstatus_wait <name> <udid> <folder>: one boot. Returns 0 when the device is up, 3
# when bootstatus says that the boot failed, or says nothing new for
# IOS_SIMULATOR_STILL_LIMIT, with the words in `boot_said`, and 1 after an error line for
# anything else. <folder> takes its log.
bootstatus_into() { exec xcrun simctl bootstatus "$1" -b > "$2" 2>&1; }

bootstatus_wait() {
  local v="$1" udid="$2" log="$3/bootstatus.log" status_file="$3/bootstatus.status"
  local pid off=0 size st=0 terminal tline ttext finished_deadline="" still_deadline
  still_deadline="$(clock_at "$IOS_SIMULATOR_STILL_LIMIT")"
  boot_said=""
  : > "$log"
  rm -f "$status_file"
  # The log is bootstatus's own. What bounded's helpers say as the tree is ended (perl,
  # of a broken pipe, on a runner that ignores SIGPIPE) would be its last line, and a
  # line written after the boot went quiet would count as the boot speaking.
  (bounded "$IOS_SIMULATOR_BOOT_LIMIT" bootstatus_into "$udid" "$log" 2>/dev/null
   echo "$?" > "$status_file") &
  pid=$!
  while [ ! -s "$status_file" ]; do
    size="$(wc -c < "$log" 2>/dev/null | tr -d ' ')"
    if [ "${size:-0}" -gt "$off" ]; then
      dd if="$log" bs=1 skip="$off" count="$((size - off))" 2>/dev/null || true
      off="$size"
      still_deadline="$(clock_at "$IOS_SIMULATOR_STILL_LIMIT")"
    fi
    if terminal="$(terminal_status "$log")"; then
      IFS=$'\t' read -r tline ttext <<< "$terminal"
      if [ -n "$ttext" ] && [ "$ttext" != Finished ]; then
        stop_tree "$pid"
        wait "$pid" 2>/dev/null || true
        boot_said="$tline $ttext"
        return 3
      fi
      if [ "$ttext" = Finished ]; then
        if [ -z "$finished_deadline" ]; then
          finished_deadline="$(clock_at "$IOS_SIMULATOR_COMMAND_LIMIT")"
        elif clock_past "$(clock_at)" "$finished_deadline"; then
          stop_tree "$pid"
          wait "$pid" 2>/dev/null || true
          echo "::error::ios-simulator: $v: the device did not boot: 'xcrun simctl bootstatus $udid -b' did not end in $IOS_SIMULATOR_COMMAND_LIMIT seconds after Finished" >&2
          return 1
        fi
      fi
    fi
    if [ -z "$finished_deadline" ] && clock_past "$(clock_at)" "$still_deadline"; then
      stop_tree "$pid"
      wait "$pid" 2>/dev/null || true
      boot_said="it stood at '$(awk 'NF { sub(/^[ \t]+/, ""); last = $0 } END { print last }' "$log")' for $IOS_SIMULATOR_STILL_LIMIT seconds"
      mac_load
      return 3
    fi
    sleep 0.1
  done
  wait "$pid" || true
  st="$(cat "$status_file")"
  size="$(wc -c < "$log" 2>/dev/null | tr -d ' ')"
  if [ "${size:-0}" -gt "$off" ]; then
    dd if="$log" bs=1 skip="$off" count="$((size - off))" 2>/dev/null || true
  fi
  if terminal="$(terminal_status "$log")"; then
    IFS=$'\t' read -r tline ttext <<< "$terminal"
    if [ -n "$ttext" ] && [ "$ttext" != Finished ]; then
      boot_said="$tline $ttext"
      return 3
    fi
  fi
  if [ "$st" = 124 ]; then
    echo "::error::ios-simulator: $v: the device did not boot: 'xcrun simctl bootstatus $udid -b' did not end in $IOS_SIMULATOR_BOOT_LIMIT seconds" >&2
    mac_load
    return 1
  fi
  if [ "$st" != 0 ]; then
    echo "::error::ios-simulator: $v: the device did not boot (exit $st)" >&2
    return 1
  fi
}

# keep_account <name> <udid> <folder>: what a device that did not boot says of itself, taken
# before it is deleted, since bootstatus gives no reason. The files go to the row's evidence
# folder; the lines that name a migrator or a watchdog also go to the job's log, which stays
# when a second device boots and the row passes. Nothing here fails the boot. <folder> holds
# bootstatus.log and, by its age, the mark of when the boot began.
keep_account() {
  local v="$1" udid="$2" work="$3" home="${IOS_SIMULATOR_HOME:-$HOME}"
  local out="${IOS_SIMULATOR_EVIDENCE:-${GITHUB_WORKSPACE:-$PWD}/test-results}"
  local base device file n=0
  mkdir -p "$out" 2>/dev/null || return 0 # passes: with no folder there is nothing to keep it in
  base="$out/ios-simulator-failed-boot-$udid"
  device="$home/Library/Developer/CoreSimulator/Devices/$udid/data"
  tail -n 300 "$work/bootstatus.log" > "$base-bootstatus.log" 2>/dev/null || true
  # The phone's own log, while the device that did not boot can still run a command.
  bounded "$IOS_SIMULATOR_ACCOUNT_LIMIT" xcrun simctl spawn "$udid" log show --last 20m --style compact --predicate \
    'process == "datamigrator" OR eventMessage CONTAINS[c] "datamigrat" OR eventMessage CONTAINS[c] "watchdog" OR ((process == "launchd" OR process == "runningboardd") AND (eventMessage CONTAINS[c] "terminat" OR eventMessage CONTAINS[c] "exceeded"))' \
    2>&1 | tail -n 600 > "$base-device.log" || true
  # The migrator's own lines, all of them and the info ones too: why it saved a migration
  # as failed can stand at its start, long before the end, in no plugin's result.
  bounded "$IOS_SIMULATOR_ACCOUNT_LIMIT" xcrun simctl spawn "$udid" log show --info --last 20m --style compact --predicate \
    'process == "datamigrator"' > "$base-datamigrator.log" 2>&1 || true
  tail -n 400 "$home/Library/Logs/CoreSimulator/$udid/system.log" > "$base-system.log" 2>/dev/null || true
  # Crash and watchdog reports of this boot, the Mac's and the phone's, and the migrator's
  # own record. The names end in .txt, which the row uploads.
  while IFS= read -r file; do
    n=$((n + 1))
    dd if="$file" of="$base-report$n-${file##*/}.txt" bs=1000 count=200 2>/dev/null || true
    [ "$n" -lt 8 ] || break
  done < <(find "$home/Library/Logs/DiagnosticReports" "$device/Library/Logs/CrashReporter" -type f \
    -newer "$work/boot-began" 2>/dev/null || true)
  while IFS= read -r file; do
    plutil -p "$file" > "$base-${file##*/}.txt" 2>/dev/null ||
      dd if="$file" of="$base-${file##*/}.txt" bs=1000 count=200 2>/dev/null || true
  done < <(find "$device" -maxdepth 6 -type f -iname '*migrat*' -newer "$work/boot-began" 2>/dev/null | sed -n 1,4p || true)
  echo "::group::ios-simulator: $v: what the device that did not boot says of itself"
  cat "$base-device.log" "$base-system.log" 2>/dev/null |
    grep -iE 'datamigrat|watchdog|8badf00d|exceeded|timed out|terminat' | tail -n 40 | cut -c1-300 || echo "no line of its logs names a migrator or a watchdog"
  grep -iE 'migration failure|progress window|screen class' "$base-datamigrator.log" 2>/dev/null | cut -c1-300 | sed -n 1,10p || true
  echo "kept: $(find "$out" -name "ios-simulator-failed-boot-$udid-*" 2>/dev/null | wc -l | tr -d ' ') files under test-results, uploaded when the row fails"
  echo "::endgroup::"
}

# remake_device <name> <udid>: deletes the device and makes a new one of its type,
# runtime and name, whose id it leaves in `booted_udid`. A new iOS 27 device gets its
# daemons written off before it boots, as install_runtime.sh does it.
remake_device() {
  local v="$1" udid="$2" devices made name type runtime
  devices="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list devices -j)" ||
    { echo "::error::ios-simulator: $v: the devices were not listed" >&2; return 1; }
  made="$(jq -r --arg u "$udid" '.devices | to_entries[] | .key as $runtime | .value[] | select(.udid == $u)
    | [.name, .deviceTypeIdentifier, $runtime] | @tsv' <<< "$devices")"
  IFS=$'\t' read -r name type runtime <<< "$made"
  [ -n "${runtime:-}" ] || { echo "::error::ios-simulator: $v: 'simctl list devices' does not name the device $udid" >&2; return 1; }
  bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl shutdown "$udid" > /dev/null 2>&1 || true
  bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl delete "$udid" ||
    { echo "::error::ios-simulator: $v: the device that did not boot was not deleted" >&2; return 1; }
  booted_udid="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl create "$name" "$type" "$runtime")" ||
    { booted_udid=""; echo "::error::ios-simulator: $v: no new device '$name' was made" >&2; return 1; }
  echo "device $name: $booted_udid (created in place of $udid)"
  case "$runtime" in
    *.iOS-27 | *.iOS-27-*)
      bash "${IOS_SIMULATOR_QUIET:-$boot_lib_dir/quiet_simulator.sh}" "$booted_udid" ||
        { echo "::error::ios-simulator: $v: the daemons of quiet_services.txt were not written off" >&2; return 1; }
      ;;
  esac
}

boot_lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# booted_despite <name> <udid>: 0 when the boot that ended with `boot_said` left a device
# that serves: the status is "Data Migration Failed", every plugin the migrator saved
# succeeded, the device is booted, and Safari shows a page on it. The saved record alone
# proves nothing, since a device can be broken with every plugin done: the page decides.
booted_despite() {
  local v="$1" udid="$2" home="${IOS_SIMULATOR_HOME:-$HOME}" devices
  case "$boot_said" in
    *"Data Migration Failed") ;;
    *) return 1 ;;
  esac
  python3 -c '
import plistlib, sys
with open(sys.argv[1], "rb") as file:
    plugins = plistlib.load(file).get("DMMigrationPluginResults") or {}
done = "kDMMigrationPhaseDescriptionDidFinishWithSuccess"
sys.exit(not plugins or any(one.get("kDMMigrationPluginResultsPhaseDescription") != done for one in plugins.values()))
' "$home/Library/Developer/CoreSimulator/Devices/$udid/data/Library/Preferences/com.apple.migration.plist" 2>/dev/null || return 1
  devices="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list devices -j)" || return 1
  jq -e --arg u "$udid" 'any(.devices[][]; .udid == $u and .state == "Booted")' <<< "$devices" > /dev/null || return 1
  echo "::warning::ios-simulator: $v: bootstatus ended with Data Migration Failed, though every plugin of the migration succeeded and the device is booted; a page in Safari decides"
  IOS_SIMULATOR_UDID="$udid" bash "${IOS_SIMULATOR_PAGE:-$boot_lib_dir/prove_safari_page.sh}" && return 0 # passes: a page on it is the proof
  echo "::warning::ios-simulator: $v: no page on it, so the device did not boot"
  return 1
}

# lock_state <udid>: prints 1 when SpringBoard says the screen is locked, 0 when it says it
# is not, and nothing when it does not answer.
lock_state() {
  bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl spawn "$1" notifyutil -g com.apple.springboard.lockstate 2>/dev/null |
    sed -n 's/^com\.apple\.springboard\.lockstate \([01]\)[[:space:]]*$/\1/p'
}

# wait_unlocked <udid>: returns 0 as soon as the screen is unlocked, and after
# IOS_SIMULATOR_UNLOCK_LIMIT 1 when it is locked and 2 when no answer says.
wait_unlocked() {
  local state deadline
  deadline="$(clock_at "$IOS_SIMULATOR_UNLOCK_LIMIT")"
  while :; do
    state="$(lock_state "$1")" || state=""
    [ "$state" != 0 ] || return 0 # passes: SpringBoard says the screen is unlocked
    ! clock_past "$(clock_at)" "$deadline" || break
    sleep "$IOS_SIMULATOR_UNLOCK_PAUSE"
  done
  [ "$state" = 1 ] && return 1
  return 2
}

# unlocked_device <name> <udid> <folder>: the booted device, unlocked or booted once more.
unlocked_device() {
  local v="$1" udid="$2" said=0 status=0
  wait_unlocked "$udid" || said=$?
  if [ "$said" = 1 ]; then
    echo "::warning::ios-simulator: $v: the device is still on its lock screen $IOS_SIMULATOR_UNLOCK_LIMIT seconds after its boot, and a locked device opens no app; booting it once more"
    bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl shutdown "$udid" ||
      { echo "::error::ios-simulator: $v: the locked device was not shut down" >&2; return 1; }
    bootstatus_wait "$v" "$udid" "$3" || status=$?
    # A migration that was saved as failed is said to have failed on every boot after it.
    if [ "$status" = 3 ] && booted_despite "$v" "$udid"; then status=0; fi
    if [ "$status" = 3 ]; then echo "::error::ios-simulator: $v: the locked device did not boot again: $boot_said" >&2; fi
    [ "$status" = 0 ] || return 1
    said=0
    wait_unlocked "$udid" || said=$?
  fi
  case "$said" in
    0) echo "ios-simulator: $v: the screen is unlocked" ;;
    1)
      echo "::error::ios-simulator: $v: the device is still locked after its second boot (com.apple.springboard.lockstate is 1), so it can open no app" >&2
      return 1
      ;;
    *) echo "::warning::ios-simulator: $v: the device did not say whether its screen is locked, so that was not checked" ;;
  esac
}

boot_device() {
  local v="$1" logs="$3" status=0
  booted_udid="$2"
  touch "$logs/boot-began"
  bootstatus_wait "$v" "$booted_udid" "$logs" || status=$?
  if [ "$status" = 3 ]; then
    keep_account "$v" "$booted_udid" "$logs"
    if booted_despite "$v" "$booted_udid"; then
      status=0
    else
      echo "::warning::ios-simulator: $v: the device did not boot: $boot_said; booting once more, with a new device"
      status=0
      remake_device "$v" "$booted_udid" || status=1
      if [ "$status" = 0 ]; then
        touch "$logs/boot-began"
        bootstatus_wait "$v" "$booted_udid" "$logs" || status=$?
        if [ "$status" = 3 ]; then
          keep_account "$v" "$booted_udid" "$logs"
          if booted_despite "$v" "$booted_udid"; then
            status=0
          else
            echo "::error::ios-simulator: $v: the device did not boot: $boot_said; it was the second device" >&2
            status=1
          fi
        fi
      fi
    fi
  fi
  [ "$status" = 0 ] || return 1
  unlocked_device "$v" "$booted_udid" "$logs"
}
