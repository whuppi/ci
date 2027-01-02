#!/usr/bin/env bash
# The probe's stand-in for add_user_arm64.sh: it watches a pulled system's first boot for ten
# minutes from the first ssh answer, and records what the guest says of any restart. With
# PROBE_USER=true it makes the user runner first, by the tree's own guest script, once and
# with no second try. It ends with a failure, so that the caller ends the machine.
#
# Usage: add_user_arm64.sh <state folder>
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
vm="$(cd "$1" && pwd)"
source "$here/macos_vm_lib.sh"
out="${PROBE_OUT:?}"
say() { echo "probe: $(date +%s) $*" | tee -a "$out/probe.txt"; }

began=$SECONDS
deadline="$(clock_at "$MACOS_VM_LOGIN_LIMIT")"
while :; do
  vm_alive || { say "NOT MEASURED: the machine ended before ssh answered"; exit 1; }
  ssh-keyscan -T "$MACOS_VM_TRY_LIMIT" -t ed25519 -p "$(cat "$vm/port")" 127.0.0.1 2>/dev/null |
    awk '$2 == "ssh-ed25519" { print $2 " " $3 }' > "$vm/hostkey" || true
  if [ -s "$vm/hostkey" ]; then break; fi
  if clock_past "$(clock_at)" "$deadline"; then say "NOT MEASURED: ssh did not answer"; exit 1; fi
  sleep "$MACOS_VM_LOGIN_PAUSE"
done
say "ssh answered after $((SECONDS - began)) s"
vm_known_host "$vm/hostkey"
export VM_LOGIN="admin"
vm_wait_login || { say "NOT MEASURED: admin cannot log in"; exit 1; }
from=$SECONDS

# As root in the guest, through admin: copied first, since bounded gives a command no stdin.
cat > "$vm/record.sh" <<'EOF'
# record.sh <label> [<epoch of the start after a restart>]
export PATH="$PATH:/usr/sbin:/sbin"
echo "== $1 at $(date '+%F %T'); $(sw_vers -productVersion) $(sw_vers -buildVersion)"
sysctl -n kern.boottime kern.bootsessionuuid
echo "== last"; last -12 reboot shutdown
echo "== processes"; ps -axo lstart,pid,ppid,user,command | cut -c1-220
echo "== launchd jobs"; launchctl list
EOF
cat > "$vm/after.sh" <<'EOF'
# after.sh <epoch of the start after a restart, or 0>
export PATH="$PATH:/usr/sbin:/sbin"
echo "== previous shutdown cause"
log show --last 30m --style compact --predicate 'eventMessage CONTAINS "Previous shutdown cause" OR eventMessage CONTAINS "Previous sleep cause"' 2>&1
echo "== nvram"; nvram -p | grep -aiE "panic|shutdown|boot-|reboot" | cut -c1-2000
echo "== reports"; ls -laT /Library/Logs/DiagnosticReports /var/db/diagnostics 2>&1
for f in /Library/Logs/DiagnosticReports/*.panic /Library/Logs/DiagnosticReports/*hutdown* /Library/Logs/DiagnosticReports/*estart* /Library/Logs/DiagnosticReports/*.ips; do
  [ -f "$f" ] && { echo "-- $f"; head -c 30000 "$f"; echo; }
done
echo "== shutdown.log"; tail -n 200 /var/db/diagnostics/shutdown.log 2>&1
echo "== install.log"; grep -iE "restart|reboot|shutdown|shutting" /var/log/install.log | tail -n 80
if [ "$1" != 0 ]; then
  start="$(date -r "$(($1 - 240))" '+%F %T')"; end="$(date -r "$(($1 + 2))" '+%F %T')"
  echo "== the log from $start to $end"
  log show --info --style compact --start "$start" --end "$end" 2>&1 | gzip -c > /tmp/before.log.gz
  log show --style compact --start "$start" --end "$end" --predicate 'eventMessage CONTAINS[c] "reboot" OR eventMessage CONTAINS[c] "shutdown" OR eventMessage CONTAINS[c] "shutting down" OR eventMessage CONTAINS[c] "restart the" OR process == "shutdown" OR process == "reboot"' 2>&1 | cut -c1-500 | tail -n 200
fi
cat /var/log/com.apple.xpc.launchd/launchd.log* 2> /dev/null | gzip -c > /tmp/launchd.log.gz
echo "== launchd's words of an end"
gzip -dc /tmp/launchd.log.gz | grep -iE "reboot|shutdown|shutting down|halt|userspace" | tail -n 60 | cut -c1-400
EOF
copy() { vm_ssh_password 'cat > /tmp/record.sh' < "$vm/record.sh" && vm_ssh_password 'cat > /tmp/after.sh' < "$vm/after.sh"; }
guest_root() { vm_ssh_password "echo admin | sudo -S -p '' sh $1"; }
session() { vm_ssh_password 'sysctl -n kern.bootsessionuuid'; }
record() { bounded 300 guest_root "/tmp/record.sh $1" >> "$out/record-$1.txt" 2>&1 || echo "record $1 did not end" >> "$out/record-$1.txt"; }

bounded 120 copy || say "the record scripts did not reach the guest"
first="$(bounded_out 60 session)" || first=""
say "boot session $first"
record start
if [ "${PROBE_USER:-false}" = true ]; then
  make_user() { vm_ssh_password 'cat > /tmp/user.sh && echo admin | sudo -S sh /tmp/user.sh' < "$here/guest_arm64_user.sh"; }
  code=0
  bounded "$MACOS_VM_LOGIN_LIMIT" make_user > "$out/make-user.txt" 2>&1 || code=$?
  say "the user was made: exit $code"
fi

restarts=0 minute=0
while [ $((SECONDS - from)) -lt 600 ]; do
  vm_alive || { say "the machine ended $((SECONDS - from)) s after the first ssh answer"; break; }
  now="$(bounded_out 60 session 2>/dev/null)" || now=""
  if [ -n "$now" ] && [ -n "$first" ] && [ "$now" != "$first" ]; then
    restarts=$((restarts + 1))
    # kern.boottime is "{ sec = <epoch>, usec = ... }".
    booted="$(bounded_out 60 vm_ssh_password 'sysctl -n kern.boottime' | sed -n 's/^{ sec = \([0-9]*\),.*/\1/p')"
    say "RESTART $restarts seen $((SECONDS - from)) s after the first ssh answer: the guest started again at ${booted:-?}"
    bounded 120 copy || true
    record "restart$restarts"
    bounded 900 guest_root "/tmp/after.sh ${booted:-0}" > "$out/after-$restarts.txt" 2>&1 || echo "after.sh did not end" >> "$out/after-$restarts.txt"
    for name in before.log.gz launchd.log.gz; do
      bounded_out 300 vm_ssh_password "cat /tmp/$name" > "$out/$restarts-$name" 2>/dev/null || true
    done
    first="$now"
  fi
  if [ $(((SECONDS - from) / 60)) -gt "$minute" ] && [ "$minute" -lt 3 ]; then
    minute=$((minute + 1))
    record "minute$minute"
  fi
  sleep 5
done
watched=$((SECONDS - from))
if [ "$restarts" = 0 ]; then
  # The same record of a boot with no restart, to set beside one with.
  bounded 900 guest_root "/tmp/after.sh 0" > "$out/after-0.txt" 2>&1 || true
  bounded_out 300 vm_ssh_password 'cat /tmp/launchd.log.gz' > "$out/0-launchd.log.gz" 2>/dev/null || true
fi
say "watched $watched s; restarts the guest says: $restarts; resets the monitor says: $(grep -c 'the ARM system resets the machine' "$vm/qemu.log")"
echo "$watched $restarts" > "$out/watched"
exit 1
