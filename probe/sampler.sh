#!/usr/bin/env bash
# The guest's recorder: a root daemon, outside every ssh session, that posts one sample to
# the runner every few seconds, so that what it saw outlives the guest.
#   install  copies itself to /Library/Probe and starts the daemon (the runner user, sudo)
#   run      samples until it is ended
# SAMPLER_URL, SAMPLER_PAUSE, SAMPLER_DIR, SAMPLER_ROUNDS (0 is forever), SAMPLER_LOG_CMD
# and SAMPLER_CRASH_DIRS are for the tries off the guest.
set -u

url="${SAMPLER_URL:-http://10.0.2.2:8765/}"
pause="${SAMPLER_PAUSE:-5}"
dir="${SAMPLER_DIR:-/Library/Probe}"
rounds="${SAMPLER_ROUNDS:-0}"

case "${1:-}" in
  install)
    sudo mkdir -p /Library/Probe || exit 1
    sudo cp "$0" /Library/Probe/sampler.sh || exit 1
    sudo tee /Library/LaunchDaemons/local.probe.sampler.plist > /dev/null <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>local.probe.sampler</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>/Library/Probe/sampler.sh</string><string>run</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>/Library/Probe/out.log</string>
  <key>StandardErrorPath</key><string>/Library/Probe/out.log</string>
</dict>
</plist>
PLIST
    sudo launchctl bootstrap system /Library/LaunchDaemons/local.probe.sampler.plist || exit 1
    echo "probe: the sampler is installed"
    ;;
  run)
    mkdir -p "$dir"
    : > "$dir/log.txt"
    : > "$dir/seen"
    log_cmd="${SAMPLER_LOG_CMD:-log stream --style compact --predicate 'process == \"launchd\" OR process == \"sshd\" OR process == \"sshd-session\" OR process == \"loginwindow\" OR process == \"powerd\" OR eventMessage CONTAINS[c] \"shutdown\"'}"
    bash -c "$log_cmd" > "$dir/log.txt" 2>&1 &
    stream=$!
    trap 'kill "$stream" 2>/dev/null' EXIT
    crash_dirs="${SAMPLER_CRASH_DIRS:-/Library/Logs/DiagnosticReports /Users/runner/Library/Logs/DiagnosticReports}"
    sent=1
    round=0
    while :; do
      round=$((round + 1))
      {
        echo "=== guest $(date -u +%H:%M:%S) up: $(uptime)"
        vm_stat 2>/dev/null | sed -n '2,7p' | tr '\n' ' '
        echo
        sysctl -n vm.swapusage 2>/dev/null
        echo "--- busiest"
        ps -Axo pid,ppid,user,%cpu,rss,etime,command -r 2>/dev/null | sed -n '1,13p' | cut -c1-180
        echo "--- ssh"
        ps -Axo pid,ppid,user,etime,command 2>/dev/null | grep '[s]shd' | cut -c1-180
        echo "--- who"
        who
        echo "--- user domain"
        launchctl print "user/$(id -u runner 2>/dev/null || id -u)" 2>&1 | sed -n '1,14p'
        for d in $crash_dirs; do
          for f in "$d"/*; do
            [ -f "$f" ] || continue  # passes: a folder with no report
            grep -qxF "$f" "$dir/seen" && continue
            printf '%s\n' "$f" >> "$dir/seen"
            echo "--- report $f"
            head -c 20000 "$f"
            echo
          done
        done
        total="$(wc -l < "$dir/log.txt" | tr -d ' ')"
        if [ "$total" -ge "$sent" ]; then
          echo "--- system log"
          sed -n "${sent},${total}p" "$dir/log.txt" | tail -n 300 | cut -c1-300
          sent=$((total + 1))
        fi
      } > "$dir/sample.txt" 2>&1
      curl -s --max-time 5 --data-binary @"$dir/sample.txt" "$url" > /dev/null 2>&1
      [ "$rounds" = 0 ] || [ "$round" -lt "$rounds" ] || break
      sleep "$pause"
    done
    ;;
  *)
    echo "usage: sampler.sh install | run" >&2
    exit 2
    ;;
esac
