#!/usr/bin/env bash
# Checks that Safari's driver gives a session.
#
# The check of the safari capability: `make check-safari` runs it, on a macOS
# runner after the capability switched remote automation on, or on a Mac where
# `sudo safaridriver --enable` was run once. It starts safaridriver on a port
# and asks it for a session, which is the first thing a test program asks and
# which the driver refuses until automation is allowed. It fails on any other
# system, since only macOS has Safari.
#
# Env: SAFARI_PORT, the port to start the driver on (default 4567).
#
# Overrides for the offline test (check_safari_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   SAFARI_SYSTEM   the system name `uname -s` prints (default: ask uname)
#   SAFARI_DRIVER   the driver to start (default safaridriver)
#   SAFARI_CURL     the program that posts the request (default /usr/bin/curl)
#   SAFARI_TRIES    how many times to ask before giving up, a second apart
#                   (default 10)
#
# Usage: check_safari.sh
set -euo pipefail

die() {
  echo "::error::safari: $*" >&2
  exit 1
}

system="${SAFARI_SYSTEM:-$(uname -s)}"
[ "$system" = Darwin ] || die "Safari exists on macOS only; this system is $system"

driver="${SAFARI_DRIVER:-safaridriver}"
curl="${SAFARI_CURL:-/usr/bin/curl}"
port="${SAFARI_PORT:-4567}"
tries="${SAFARI_TRIES:-10}"

"$driver" --port "$port" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT

answer=""
try=0
while [ "$try" -lt "$tries" ]; do
  answer="$("$curl" -fsS -m 60 -X POST -H 'Content-Type: application/json' -d '{"capabilities":{"alwaysMatch":{"browserName":"Safari"}}}' "http://127.0.0.1:$port/session" || true)"
  if [ -n "$answer" ]; then break; fi
  try=$((try + 1))
  sleep 1
done

echo "$answer"
case "$answer" in
  *'"sessionId"'*) echo "session OK" ;;
  *) die "safaridriver gave no session on port $port: ${answer:-no answer}" ;;
esac
