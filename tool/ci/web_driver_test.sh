#!/usr/bin/env bash
# Tests: tool/web_driver.sh
# Proves tool/web_driver.sh offline: stub drivers stand first on PATH, one that
# listens on its port (a Python HTTP server), one that never listens and one
# that ends at once. Covers a call with no arguments, an unknown browser, a
# call with no `--`, a PATH with no driver, the command's exit code passed
# through, the driver stopped after the command, geckodriver found through
# GECKOWEBDRIVER, a driver that never listens, and a driver that ends early.
# Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
tool="$(dirname "$here")/web_driver.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

# A stub that takes the port from `--port=N` or `--port N` and listens on it.
listening_stub() { # listening_stub <folder> <name>
  mkdir -p "$1"
  cat > "$1/$2" <<'STUB'
#!/usr/bin/env bash
port=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --port=*) port="${1#--port=}" ;;
    --port) shift; port="$1" ;;
  esac
  shift
done
exec python3 -m http.server "$port" --bind 127.0.0.1 > /dev/null 2>&1
STUB
  chmod +x "$1/$2"
}
listening_stub "$dir/listens" chromedriver
listening_stub "$dir/listens" geckodriver
mkdir -p "$dir/silent" "$dir/dies"
printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$dir/silent/chromedriver"
printf '#!/usr/bin/env bash\nexit 3\n' > "$dir/dies/chromedriver"
chmod +x "$dir/silent/chromedriver" "$dir/dies/chromedriver"

# A PATH that holds the programs the tool needs and no driver: symlinks to
# bash, sleep, uname, python3 and the other small tools it calls.
mkdir -p "$dir/bare"
for prog in bash sleep uname python3 kill; do
  found=$(command -v "$prog") || { echo "FAIL: $prog is not installed" >&2; exit 1; }
  ln -s "$found" "$dir/bare/$prog"
done
for prog in sh true; do
  found=$(command -v "$prog") || { echo "FAIL: $prog is not installed" >&2; exit 1; }
  ln -s "$found" "$dir/bare/$prog"
done

port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')

fail() { echo "FAIL: $1" >&2; exit 1; }
run() { # run <PATH> <expected exit> <args>...; output in $dir/out and $dir/err
  local path="$1" want="$2"; shift 2
  local got=0
  PATH="$path" WEB_DRIVER_LIMIT="${WEB_DRIVER_LIMIT:-10}" bash "$tool" "$@" > "$dir/out" 2> "$dir/err" || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" "$dir/err" >&2; fail "exit $got, expected $want ($*)"; }
}
listens() { (exec 3<> "/dev/tcp/127.0.0.1/$port") 2> /dev/null; }

# 1. No arguments.
run "$dir/bare" 2
echo "ok: no arguments is a usage error"

# 2. An unknown browser.
run "$dir/bare" 2 edge 4444 -- true
grep -q "unknown browser: edge" "$dir/err" || fail "unknown browser: the reason is missing"
echo "ok: an unknown browser is refused"

# 3. No `--`.
run "$dir/bare" 2 chrome "$port" true
echo "ok: a call with no -- is a usage error"

# 4. No driver on PATH.
run "$dir/bare" 127 chrome "$port" -- true
grep -q "chromedriver not found" "$dir/err" || fail "no driver: the reason is missing"
echo "ok: a missing driver exits 127"

# 5. A listening driver: the command's exit code is the tool's.
run "$dir/listens:$dir/bare" 0 chrome "$port" -- true
grep -qx "web driver: chromedriver on port $port" "$dir/out" || fail "listening: the driver line is missing"
run "$dir/listens:$dir/bare" 7 chrome "$port" -- sh -c 'exit 7'
echo "ok: the command's exit code passes through"

# 6. The driver is stopped once the command has returned.
tries=10
while listens && [ "$tries" -gt 0 ]; do sleep 0.2; tries=$((tries - 1)); done
! listens || fail "the driver still listens on $port after the command returned"
echo "ok: the driver is stopped after the command"

# 7. geckodriver off PATH, found through GECKOWEBDRIVER.
GECKOWEBDRIVER="$dir/listens" run "$dir/bare" 0 firefox "$port" -- true
grep -qx "web driver: geckodriver on port $port" "$dir/out" || fail "firefox: the driver line is missing"
echo "ok: geckodriver is found through GECKOWEBDRIVER"

# 8. A driver that never listens.
WEB_DRIVER_LIMIT=2 run "$dir/silent:$dir/bare" 1 chrome "$port" -- true
grep -q "did not listen" "$dir/err" || fail "silent: the reason is missing"
echo "ok: a driver that never listens fails after the wait"

# 9. A driver that ends at once.
run "$dir/dies:$dir/bare" 1 chrome "$port" -- true
grep -q "ended before it listened" "$dir/err" || fail "dies: the reason is missing"
echo "ok: a driver that ends early fails"

echo "web_driver_test: all cases pass"
