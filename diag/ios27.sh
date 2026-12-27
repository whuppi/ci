#!/bin/bash
# One variant of the iOS 27 simulator load experiment. Usage: ios27.sh A..H, or P
# (E plus the daemons still at the top of E's process lists), R (F plus P's list).
set -u
v="$1"
out="$RUNNER_TEMP/diag"
mkdir -p "$out"

# limit <seconds> <command...>: the command is killed by an alarm; 142 is a timeout.
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
now() { date +%s; }
load1() { sysctl -n vm.loadavg | awk '{ print $2 }'; }
group() { echo "::group::$*"; }
endgroup() { echo "::endgroup::"; }
step() { echo "== $(date -u +%T) load=$(load1) $*"; }

case "$v" in
  A | D | E | H | P) xcode=/Applications/Xcode_27.2.app build=24B8117 version=27.2 model='iPhone 17e' ;;
  B | F | R) xcode=/Applications/Xcode_27.3.app build=24B8117 version=27.2 model='iPhone 17e' ;;
  C) xcode=/Applications/Xcode_27.3.app build='' version=27.3 model='iPhone 17e' ;;
  G) xcode=/Applications/Xcode_27.1.app build=24A94425 version=27.1 model='iPhone Duo' ;;
  *) echo "unknown variant $v" >&2; exit 2 ;;
esac

step "select $xcode"
sudo xcode-select -s "$xcode" || exit 1
case "$v" in
  B | C | F | R)
    step "xcodebuild -runFirstLaunch"
    limit 600 sudo xcodebuild -runFirstLaunch
    echo "exit $?"
    ;;
esac

group "machine"
echo "image ${ImageOS:-?} ${ImageVersion:-?}"
xcodebuild -version
echo "CoreSimulator $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' /Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/Info.plist)"
echo "cores $(sysctl -n hw.ncpu) memory $(($(sysctl -n hw.memsize) / 1024 / 1024 / 1024)) GB"
limit 300 xcrun simctl runtime list
endgroup

if [ "$v" = D ] || [ "$v" = F ] || [ "$v" = R ]; then
  group "quiet host"
  sudo mdutil -a -i off
  echo "--- labels in the system domain"
  sudo launchctl print system 2>/dev/null | grep -i -E 'spindump|reportcrash' || echo "none found"
  echo "--- labels in the user domain"
  launchctl print "gui/$(id -u)" 2>/dev/null | grep -i -E 'spindump|reportcrash' || echo "none found"
  for l in $(sudo launchctl print system 2>/dev/null | grep -i -o -E 'com\.apple\.(spindump|ReportCrash)[A-Za-z._]*' | sort -u); do
    echo "system/$l disable"
    sudo launchctl disable "system/$l"
    echo "  exit $?"
    sudo launchctl bootout "system/$l"
    echo "  bootout exit $?"
  done
  for l in $(launchctl print "gui/$(id -u)" 2>/dev/null | grep -i -o -E 'com\.apple\.(spindump|ReportCrash)[A-Za-z._]*' | sort -u); do
    echo "gui/$(id -u)/$l disable"
    launchctl disable "gui/$(id -u)/$l"
    echo "  exit $?"
    launchctl bootout "gui/$(id -u)/$l"
    echo "  bootout exit $?"
  done
  endgroup
fi

if [ "$v" = C ]; then
  step "download iOS 27.3"
  start=$(now)
  limit 900 xcodebuild -downloadPlatform iOS -buildVersion 27.3 2>&1 | tr '\r' '\n' | tail -n 3
  echo "download took $(($(now) - start)) s"
  limit 300 xcrun simctl runtime list
fi

step "find the runtime"
runtimes="$(limit 300 xcrun simctl list runtimes -j)" || { echo "list runtimes failed before the boot"; exit 1; }
if [ -n "$build" ]; then
  rt="$(jq -r --arg b "$build" '[.runtimes[] | select(.platform == "iOS" and .buildversion == $b)] | first | .identifier // empty' <<< "$runtimes")"
else
  rt="$(jq -r --arg ver "$version" --arg m "$model" '[.runtimes[] | select(.platform == "iOS" and .version == $ver and any(.supportedDeviceTypes[]?; .name == $m))] | first | .identifier // empty' <<< "$runtimes")"
fi
[ -n "$rt" ] || { echo "no runtime for $version $build $model"; jq -r '.runtimes[] | "\(.platform) \(.version) \(.buildversion) \(.identifier)"' <<< "$runtimes"; exit 1; }
echo "runtime $rt"
udid="$(limit 300 xcrun simctl create diag "$model" "$rt")" || { echo "simctl create failed: $udid"; exit 1; }
echo "device $udid ($model)"

if [ "$v" = H ]; then
  group "daemons disabled before the first boot"
  store="/private/var/tmp/com.apple.CoreSimulator.SimDevice.$udid"
  mkdir -p "$store"
  {
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
    echo '<plist version="1.0"><dict>'
    while read -r l; do echo "<key>$l</key><true/>"; done < "$GITHUB_WORKSPACE/diag/labels.txt"
    echo '</dict></plist>'
  } > "$store/disabled.plist"
  plutil -lint "$store/disabled.plist"
  echo "$(grep -c '<true/>' "$store/disabled.plist") labels written"
  endgroup
fi

step "boot"
start=$(now)
limit 700 xcrun simctl bootstatus "$udid" -b
status=$?
booted=$(($(now) - start))
echo "bootstatus exit $status after $booted s"
boot_end=$(now)

if [ "$v" = H ]; then
  echo "disabled store after boot:"
  grep -c '<true/>' "/private/var/tmp/com.apple.CoreSimulator.SimDevice.$udid/disabled.plist" || true
fi

quiet_simulator() {
  echo "start $(date -u +%T)"
  limit 60 xcrun simctl spawn "$udid" launchctl list > "$out/sim_list.txt" 2>&1
  echo "launchctl list exit $?, $(wc -l < "$out/sim_list.txt" | tr -d ' ') lines"
  echo "--- matching labels"
  grep -i -E 'siri|warm|mds|spotlight|setstore|softwareupdate' "$out/sim_list.txt" || echo "none"
  {
    grep -i -E 'siri|warm|mds|spotlight|setstore|softwareupdate' "$out/sim_list.txt" | awk '{ print $3 }'
    grep -E 'siri|searchd|searchtoold|spotlight|PosterBoard|chronod|photoanalysis|mediaanalysis|intelligence|generative' "$GITHUB_WORKSPACE/diag/labels.txt"
  } | sort -u > "$out/quiet.txt"
  echo "$(wc -l < "$out/quiet.txt" | tr -d ' ') labels to disable"
  while read -r l; do
    said="$(limit 45 xcrun simctl spawn "$udid" launchctl disable "system/$l" 2>&1)"
    a=$?
    said2="$(limit 45 xcrun simctl spawn "$udid" launchctl bootout "system/$l" 2>&1)"
    b=$?
    echo "$(date -u +%T) $l disable=$a bootout=$b $said $said2"
  done < "$out/quiet.txt"
  # Keys large projects set for Siri and suggestions; what the write answers is printed.
  limit 45 xcrun simctl spawn "$udid" defaults write com.apple.assistant.support 'Assistant Enabled' -bool NO
  echo "assistant defaults exit $?"
  limit 45 xcrun simctl spawn "$udid" defaults write com.apple.suggestions SuggestionsAppLibraryEnabled -bool NO
  echo "suggestions defaults exit $?"
  echo "done $(date -u +%T), $(($(now) - boot_end)) s after the boot"
}
# E+ only. On the host, then in the simulator. What a test run could lose:
#   mds, mds_stores (mdutil off)   Spotlight search of the Mac's files
#   SafariBookmarksSyncAgent       the Mac's iCloud bookmark sync (no account here)
#   mlhostd                        the Mac's own on-device ML jobs
#   amsengagementd (simulator)     App Store engagement prompts
#   apsd (simulator)               remote push: an app gets no push token
quiet_extra() {
  for l in com.apple.amsengagementd com.apple.apsd; do
    said="$(limit 45 xcrun simctl spawn "$udid" launchctl disable "system/$l" 2>&1)"
    a=$?
    said2="$(limit 45 xcrun simctl spawn "$udid" launchctl bootout "system/$l" 2>&1)"
    b=$?
    echo "$(date -u +%T) $l disable=$a bootout=$b $said $said2"
  done
  sudo mdutil -a -i off
  echo "mdutil exit $?"
  launchctl disable "gui/$(id -u)/com.apple.SafariBookmarksSyncAgent"
  echo "SafariBookmarksSyncAgent disable exit $?"
  launchctl bootout "gui/$(id -u)/com.apple.SafariBookmarksSyncAgent"
  echo "SafariBookmarksSyncAgent bootout exit $?"
  sudo launchctl disable system/com.apple.mlhostd
  echo "mlhostd disable exit $?"
  sudo launchctl bootout system/com.apple.mlhostd
  echo "mlhostd bootout exit $?"
}
quiet_pid=""
if [ "$v" = P ] || [ "$v" = R ]; then
  { quiet_extra; quiet_simulator; } > "$out/quiet.log" 2>&1 &
  quiet_pid=$!
elif [ "$v" = E ] || [ "$v" = F ]; then
  quiet_simulator > "$out/quiet.log" 2>&1 &
  quiet_pid=$!
fi

# The real proof on the recipe: once the quieting has ended, the capability's own
# page proof, then the phone-browser suite again and again for ten minutes.
if [ "${PROOF:-}" = 1 ]; then
  wait "$quiet_pid"
  cat "$out/quiet.log"
  echo "READY $(($(now) - boot_end)) s after the boot, load $(load1)"
  export IOS_SIMULATOR_UDID="$udid"
  start=$(now)
  bash actions/capabilities/ios-simulator/prove_safari_page.sh || { echo "PROOF page proof failed after $(($(now) - start)) s, load $(load1)"; exit 1; }
  echo "PROOF page loaded in $(($(now) - start)) s, load $(load1)"
  start=$(now)
  runs=0
  failed=0
  while [ $(($(now) - start)) -lt 600 ]; do
    s=$(now)
    PHONE=iphone-safari PHONE_DEVICE="$udid" PHONE_DART=dart bash tool/ci/check_phone_browser.sh > "$out/suite.log" 2>&1
    rc=$?
    runs=$((runs + 1))
    [ "$rc" = 0 ] || { failed=$((failed + 1)); tail -n 30 "$out/suite.log"; }
    echo "SUITE run $runs exit $rc took $(($(now) - s)) s, load $(load1)"
  done
  grep -m1 'phone-browser: iphone-safari ran the suite' "$out/suite.log"
  echo "PROOF $runs suite runs in $(($(now) - start)) s, $failed failed"
  [ "$failed" = 0 ]
  exit
fi

# Ten minutes of samples, every 30 seconds, once a minute the processes.
: > "$out/samples"
next=0
minute=0
while :; do
  t=$(($(now) - boot_end))
  [ "$t" -le 600 ] || break
  l="$(load1)"
  s=$(now)
  limit 150 xcrun simctl list runtimes -j > /dev/null 2>&1
  rc=$?
  took=$(($(now) - s))
  [ "$rc" -ne 142 ] || took=150
  echo "$t $l $took $rc" >> "$out/samples"
  echo "sample t=${t}s load=$l list_runtimes=${took}s exit=$rc"
  if [ "$t" -ge $((minute * 60)) ]; then
    minute=$((t / 60 + 1))
    group "host processes at ${t}s"
    ps -Ao pcpu,pmem,comm -r | head -16
    endgroup
    if [ "$t" -ge 300 ] && [ ! -e "$out/top5" ]; then
      ps -Ao pcpu,comm -r | sed -n 2,4p | awk '{ c = $1; $1 = ""; sub(/^ .*\//, ""); printf "%s %s%%; ", $0, c }' > "$out/top5"
    fi
    group "processes inside the simulator at ${t}s"
    limit 30 xcrun simctl spawn "$udid" ps -Ao pcpu,comm -r 2>&1 | head -12
    endgroup
  fi
  next=$((next + 30))
  wait_for=$((next - ($(now) - boot_end)))
  if [ "$wait_for" -gt 0 ]; then sleep "$wait_for"; else next=$(($(now) - boot_end)); fi
done

if [ -n "$quiet_pid" ]; then
  group "quieting the simulator"
  kill "$quiet_pid" 2>/dev/null && echo "it had not finished when the samples ended"
  cat "$out/quiet.log"
  endgroup
fi

# Why diagnosticd runs hot: who is subscribed to the logs, and which simulator
# processes wrote the most lines in the last two minutes. After the samples.
group "who reads the logs"
ps -Ao pid,ppid,pcpu,command | grep -E '[l]og (stream|show)|[d]iagnosticd' | cut -c1-200
echo "--- simulator log lines per process, last 2 minutes"
limit 120 xcrun simctl spawn "$udid" log show --last 2m --style compact > "$out/sim_log.txt" 2>&1
echo "log show exit $?, $(wc -l < "$out/sim_log.txt" | tr -d ' ') lines"
awk '{ print $4 }' "$out/sim_log.txt" | sed 's/[[:][0-9].*//' | sort | uniq -c | sort -rn | head -15
endgroup

# <mark in minutes>: the load of the first sample at or after it.
at_mark() { awk -v m="$(($1 * 60 - 15))" '$1 >= m { print $2; found = 1; exit } END { if (!found) print "-" }' "$out/samples"; }
slowest=$(awk 'BEGIN { m = 0 } $3 > m { m = $3 } END { print m }' "$out/samples")
last=$(tail -n 1 "$out/samples" | awk '{ print $3 "s@" $1 }')
calm=$(awk '{ t[NR] = $1; l[NR] = $2; k[NR] = $3; n = NR } END { ok = 1; seen = 0; for (i = 1; i <= n; i++) if (t[i] >= t[n] - 180) { seen++; if (l[i] >= 20 || k[i] >= 5) ok = 0 } print (ok && seen >= 3) ? "yes" : "no" }' "$out/samples")
after_first=$(awk 'NR > 1 && $3 > m { m = $3 } END { print m + 0 }' "$out/samples")
echo "SUMMARY $v longest list_runtimes after the first ${after_first}s, load at the last sample $(tail -n 1 "$out/samples" | awk '{ print $2 "@" $1 }')"
settled=$(awk '{ t[NR] = $1; l[NR] = $2 } END { at = "never"; for (i = NR; i >= 1; i--) { if (l[i] >= 20) break; at = t[i] "s" } print at }' "$out/samples")
echo "SUMMARY $v load under 20 from: $settled; quieting: $(grep -o '[0-9]* s after the boot' "$out/quiet.log" 2>/dev/null || echo none)"
row="| $v | ${booted}s (exit $status) | $(at_mark 1) | $(at_mark 3) | $(at_mark 5) | $(at_mark 8) | $(at_mark 10) | ${slowest}s | $last | $calm | $(cat "$out/top5" 2>/dev/null) |"
echo "RESULT $row"
{
  echo "| variant | booted | 1m | 3m | 5m | 8m | 10m | slowest list | last list | calm | top 3 at 5m |"
  echo "|---|---|---|---|---|---|---|---|---|---|---|"
  echo "$row"
} >> "$GITHUB_STEP_SUMMARY"
