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
# Env: SAFARI_PORT, the port to start the driver on (default 4567); SAFARI_EXECUTABLE, what a
# test program starts in the driver's place (safari_launch.c in the macOS machine), so that
# the check goes the way a test does.
#
# Overrides for the offline test (check_safari_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   SAFARI_SYSTEM   the system name `uname -s` prints (default: ask uname)
#   SAFARI_DRIVER   the driver to start (default SAFARI_EXECUTABLE, else safaridriver)
#   SAFARI_CURL     the program that posts the request (default /usr/bin/curl)
#   SAFARI_ANSWER_LIMIT  seconds the driver may take to give an answer (block below, default 10)
#   SAFARI_ANSWER_PAUSE  seconds between two asks (block below, default 1)
#
# Usage: check_safari.sh
: "${SAFARI_ANSWER_LIMIT:=10}"   # seconds the driver may take to give a session
: "${SAFARI_ANSWER_PAUSE:=1}"    # seconds between two asks
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/wait_lib.sh"

die() {
  echo "::error::safari: $*" >&2
  exit 1
}

system="${SAFARI_SYSTEM:-$(uname -s)}"
[ "$system" = Darwin ] || die "Safari exists on macOS only; this system is $system"

driver="${SAFARI_DRIVER:-${SAFARI_EXECUTABLE:-safaridriver}}"
curl="${SAFARI_CURL:-/usr/bin/curl}"
port="${SAFARI_PORT:-4567}"

[ $# -eq 0 ] || die "unknown argument '$1'; usage: check_safari.sh"

"$driver" --port "$port" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT

# ask_session: posts the request and keeps the answer; it succeeds on any answer.
ask_session() {
  answer="$("$curl" -fsS -m 60 -X POST -H 'Content-Type: application/json' -d '{"capabilities":{"alwaysMatch":{"browserName":"Safari"}}}' "http://127.0.0.1:$port/session" || true)"
  [ -n "$answer" ]
}

answer=""
WAIT_SUBJECT=safari wait_until "$SAFARI_ANSWER_LIMIT" "$SAFARI_ANSWER_PAUSE" ask_session || true

echo "$answer"
case "$answer" in
  *'"sessionId"'*) echo "session OK" ;;
  *) die "safaridriver gave no session on port $port: ${answer:-no answer}" ;;
esac
