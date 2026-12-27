#!/usr/bin/env bash
# Proves hold_runner.sh offline: it ends when the stop file appears, ends when the
# minutes are up (a stub of date moves the clock), and prints the connect line
# first. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

hold() { # hold <minutes> [VAR=value...]: output in $dir/out
  local minutes="$1"
  shift
  env INPUTS_HOLD_MINUTES="$minutes" GITHUB_REPOSITORY=owner/repo GITHUB_RUN_ID=42 DEBUG_SSH_STOP_FILE="$dir/stop" \
    DEBUG_SSH_HOLD_PAUSE=1 "$@" bash "$here/hold_runner.sh" > "$dir/out" 2>&1
}

# The stop file ends the hold at once, however many minutes are left.
rm -f "$dir/stop"
( sleep 2; touch "$dir/stop" ) &
start=$SECONDS
hold 30
[ $((SECONDS - start)) -lt 20 ] || fail "the stop file did not end the hold"
wait
[ "$(cat "$dir/out")" = "holding up to 30 min; connect with tool/debug-ssh/connect.sh owner/repo 42 '<host-key line>' (the tunnel step above prints the host-key line)" ] || { cat "$dir/out" >&2; fail "the printed line differs"; }
# connect.sh takes three arguments before any command: the shell reads three from the printed one.
printed="$(sed -nE 's#^.*(tool/debug-ssh/connect\.sh [^(]*) \(.*$#\1#p' "$dir/out")"
eval "set -- $printed"
[ $# = 4 ] && [ "$2 $3 $4" = "owner/repo 42 <host-key line>" ] || fail "the printed command does not have connect.sh's three arguments: $printed"
ok "the stop file ends the hold, after the connect line"

# A stop file that is already there ends it before the first sleep.
start=$SECONDS
hold 30
[ $((SECONDS - start)) -lt 2 ] || fail "an existing stop file did not end the hold at once"
ok "an existing stop file ends the hold at once"

# The minutes end it when no stop file comes: a date stub adds 100 s per call.
rm -f "$dir/stop"
printf '0\n' > "$dir/clock"
cat > "$dir/bin/date" <<'STUB'
#!/usr/bin/env bash
t=$(cat "$CLOCK"); echo $((t + 100)) > "$CLOCK"; echo $((t + 100))
STUB
chmod +x "$dir/bin/date"
hold 1 CLOCK="$dir/clock" PATH="$dir/bin:$PATH"
[ -s "$dir/clock" ] || fail "the clock stub was not used"
ok "the minutes end the hold when no stop file comes"

echo "hold_runner_test: all cases pass"
