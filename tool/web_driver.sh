#!/usr/bin/env bash
# shellcheck shell=bash
# ────────────────────────────────────────────────────────────────────
# web_driver.sh — run a command with a browser's WebDriver server up, shared verbatim.
#
# Canonical: whuppi/ci/tool/web_driver.sh; a package's copy is taken from the tag it pins
# verbatim into each consumer's tool/. Edit the canonical + re-stamp — never a
# stamped copy. pr-checks fails a consumer PR whose stamped copy drifted.
#
# `flutter drive -d web-server` needs the browser's WebDriver server listening
# before it starts. This starts chromedriver, geckodriver or safaridriver in the
# background, waits until its port accepts a connection (never a fixed sleep),
# runs the command in the foreground, exits with the command's exit code, and
# stops the driver on the way out, whatever that code is.
#
# Usage: web_driver.sh <chrome|firefox|safari> <port> -- <command> [args...]
#
# Exit codes: 2 for a wrong call or safari off macOS, 127 when the driver is
# not found, 1 when it ends or never listens, else the command's own code.
#
# Env:
#   WEB_DRIVER_LIMIT   seconds to wait for the port (default 30)
#   WEB_DRIVER_LOG    file for the driver's output (default /dev/null)
#   GECKOWEBDRIVER    folder that holds geckodriver when it is not on PATH
#                     (GitHub's runner images set it)
# ────────────────────────────────────────────────────────────────────
set -euo pipefail

usage() {
  echo "usage: web_driver.sh <chrome|firefox|safari> <port> -- <command> [args...]" >&2
}

if [ "$#" -lt 4 ] || [ "$3" != "--" ]; then
  usage
  exit 2
fi
browser="$1"
port="$2"
case "$port" in
  '' | *[!0-9]*)
    usage
    exit 2
    ;;
esac
shift 3

case "$browser" in
  chrome) driver=chromedriver ;;
  firefox) driver=geckodriver ;;
  safari) driver=safaridriver ;;
  *)
    echo "unknown browser: $browser" >&2
    usage
    exit 2
    ;;
esac

if [ "$browser" = safari ] && [ "$(uname -s)" != Darwin ]; then
  echo "safari needs macOS" >&2
  exit 2
fi

bin=$(command -v "$driver" || true)
if [ -z "$bin" ] && [ "$browser" = firefox ] && [ -n "${GECKOWEBDRIVER:-}" ]; then
  for candidate in "$GECKOWEBDRIVER/geckodriver" "$GECKOWEBDRIVER/geckodriver.exe"; do
    if [ -f "$candidate" ] && [ -x "$candidate" ]; then
      bin="$candidate"
      break
    fi
  done
fi
if [ -z "$bin" ]; then
  echo "$driver not found: install it, or put it on PATH" >&2
  exit 127
fi

echo "web driver: $driver on port $port"
case "$browser" in
  chrome) "$bin" "--port=$port" > "${WEB_DRIVER_LOG:-/dev/null}" 2>&1 & ;;
  *) "$bin" --port "$port" > "${WEB_DRIVER_LOG:-/dev/null}" 2>&1 & ;;
esac
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true' EXIT

wait_seconds="${WEB_DRIVER_LIMIT:-30}"
tries=$((wait_seconds * 5))
listening=0
while [ "$tries" -gt 0 ]; do
  if (exec 3<> "/dev/tcp/127.0.0.1/$port") 2> /dev/null; then
    listening=1
    break
  fi
  if ! kill -0 "$pid" 2> /dev/null; then
    echo "$driver ended before it listened on $port" >&2
    exit 1
  fi
  sleep 0.2
  tries=$((tries - 1))
done
if [ "$listening" != 1 ]; then
  echo "$driver did not listen on $port within ${wait_seconds}s" >&2
  exit 1
fi

code=0
"$@" || code=$?
exit "$code"
