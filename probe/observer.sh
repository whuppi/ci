#!/usr/bin/env bash
# The runner's view of the machine every 5 s, from outside every ssh session: whether QEMU
# runs, what its monitor says, what the ssh port answers, how often a processor was reset,
# and every third time the screen. Ends when <out>/stop exists.
# Usage: observer.sh <the machine's state folder> <out folder>
set -u

vm="$1"
out="$2"
pause="${OBSERVER_PAUSE:-5}"
mkdir -p "$out/screens"
round=0

monitor() { printf '%s\n' "$1" | timeout 5 socat -T 2 - "UNIX-CONNECT:$vm/monitor" 2>/dev/null; }

# banner <port>: the server's first line, or what the connection did instead.
banner() {
  # shellcheck disable=SC2016  # $1 is the inner shell's
  timeout 6 bash -c 'exec 3<>/dev/tcp/127.0.0.1/$1 || { echo refused; exit 0; }
    if IFS= read -r -t 4 -u 3 line; then echo "${line%$'\''\r'\''}"; elif [ $? -gt 128 ]; then echo "no answer in 4 s"; else echo "closed with no banner"; fi' _ "$1" 2>/dev/null || echo "no answer"
}

while [ ! -f "$out/stop" ]; do
  if [ -f "$vm/port" ] && [ -f "$vm/pid" ]; then
    round=$((round + 1))
    now="$(date -u +%H:%M:%S)"
    alive=gone
    kill -0 "$(cat "$vm/pid")" 2>/dev/null && alive=runs
    status="$(monitor 'info status' | grep -a -o 'VM status: [a-z() -]*' | head -1)"
    resets="$(grep -a -c 'CPU Reset' "$vm/reset.log" 2>/dev/null || true)"
    echo "$now qemu $alive; ${status:-no monitor answer}; resets ${resets:-0}; ssh port: $(banner "$(cat "$vm/port")")"
    if [ $((round % 3)) -eq 1 ] && [ "$alive" = runs ]; then
      monitor "screendump $out/screen.ppm" > /dev/null
      sleep 1
      convert "$out/screen.ppm" -resize 50% "$out/screens/$(printf '%s' "$now" | tr -d :).png" 2>/dev/null
    fi
  fi
  sleep "$pause"
done
rm -f "$out/screen.ppm"
