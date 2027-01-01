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
# With --warm it asks for no session: it starts the driver, waits until the driver answers
# its status address, and ends it. The first start of safaridriver on a busy machine takes
# longer than a test program waits for it; the start after this one is quick.
#
# Env: SAFARI_PORT, the port to start the driver on (default 4567).
#
# Overrides for the offline test (check_safari_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   SAFARI_SYSTEM   the system name `uname -s` prints (default: ask uname)
#   SAFARI_DRIVER   the driver to start (default safaridriver)
#   SAFARI_CURL     the program that posts the request (default /usr/bin/curl)
#   SAFARI_ANSWER_LIMIT  seconds the driver may take to give an answer (block below, default 10)
#   SAFARI_WARM_LIMIT    seconds the driver may take to answer its status address with
#                        --warm (block below, default 120)
#   SAFARI_ANSWER_PAUSE  seconds between two asks (block below, default 1)
#
# Usage: check_safari.sh [--warm]
: "${SAFARI_ANSWER_LIMIT:=10}"   # seconds the driver may take to give a session
: "${SAFARI_ANSWER_PAUSE:=1}"    # seconds between two asks
: "${SAFARI_WARM_LIMIT:=120}"    # seconds the driver may take to answer its status address
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/wait_lib.sh"

die() {
  echo "::error::safari: $*" >&2
  exit 1
}

system="${SAFARI_SYSTEM:-$(uname -s)}"
[ "$system" = Darwin ] || die "Safari exists on macOS only; this system is $system"

driver="${SAFARI_DRIVER:-safaridriver}"
curl="${SAFARI_CURL:-/usr/bin/curl}"
port="${SAFARI_PORT:-4567}"

case "${1:-}" in
  "" | --warm) ;;
  *) die "unknown argument '$1'; usage: check_safari.sh [--warm]" ;;
esac

"$driver" --port "$port" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT

# ask_session: posts the request and keeps the answer; it succeeds on any answer.
ask_session() {
  answer="$("$curl" -fsS -m 60 -X POST -H 'Content-Type: application/json' -d '{"capabilities":{"alwaysMatch":{"browserName":"Safari"}}}' "http://127.0.0.1:$port/session" || true)"
  [ -n "$answer" ]
}

# ask_status: 0 when the driver answers, 1 not yet, 2 when it has ended.
ask_status() {
  kill -0 "$pid" 2>/dev/null || return 2
  "$curl" -fsS -m 10 "http://127.0.0.1:$port/status" > /dev/null || return 1
}

if [ "${1:-}" = --warm ]; then
  began=$SECONDS
  code=0
  WAIT_SUBJECT=safari wait_until "$SAFARI_WARM_LIMIT" "$SAFARI_ANSWER_PAUSE" ask_status || code=$?
  case "$code" in
    0) echo "safari: the driver answered after $((SECONDS - began)) s"; exit 0 ;;  # passes: the driver is warm
    2) die "safaridriver on port $port ended before it answered" ;;
    *) die "safaridriver on port $port did not answer its status address in $SAFARI_WARM_LIMIT seconds" ;;
  esac
fi

answer=""
WAIT_SUBJECT=safari wait_until "$SAFARI_ANSWER_LIMIT" "$SAFARI_ANSWER_PAUSE" ask_session || true

echo "$answer"
case "$answer" in
  *'"sessionId"'*) echo "session OK" ;;
  *) die "safaridriver gave no session on port $port: ${answer:-no answer}" ;;
esac
