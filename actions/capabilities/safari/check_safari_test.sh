#!/usr/bin/env bash
# Proves check_safari.sh offline, with stubs for safaridriver and curl.
#
# The check decides one thing: the driver gives a session. Covers: an answer
# with a sessionId passes and the driver is started on the port asked for; an
# answer without one fails and says what the driver answered; no answer at all
# fails; another system than macOS fails before the driver starts. With --warm: the
# status address is asked until it answers, and the driver is ended; one that never
# answers, or ends by itself, fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The driver stub records its arguments and stays up until the check stops it.
printf '#!/usr/bin/env bash\necho "$*" > "%s/driver-args"\nexec sleep 30\n' "$dir" > "$dir/safaridriver"
# The curl stub prints $STUB_ANSWER; one that is empty stands for a refused request.
printf '#!/usr/bin/env bash\nprintf "%%s" "$STUB_ANSWER"\n' > "$dir/curl"
chmod +x "$dir/safaridriver" "$dir/curl"

# run <system> <answer> [limit]: sets $status; output in $dir/out, $dir/err. The
# limit is set only by the case that waits for an answer that never comes; every
# other case runs with the script's own default.
run() {
  local limit=()
  rm -f "$dir/driver-args"
  status=0
  [ -z "${3:-}" ] || limit=(SAFARI_ANSWER_LIMIT="$3")
  env SAFARI_SYSTEM="$1" STUB_ANSWER="$2" SAFARI_DRIVER="$dir/safaridriver" SAFARI_CURL="$dir/curl" \
    SAFARI_PORT=4599 SAFARI_ANSWER_PAUSE=0.1 ${limit[@]+"${limit[@]}"} \
    bash "$here/check_safari.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

run Darwin '{"value":{"sessionId":"abc","capabilities":{}}}'
[ "$status" = 0 ] || fail "a session exited $status: $(cat "$dir/err")"
grep -F "session OK" "$dir/out" > /dev/null || fail "no 'session OK': $(cat "$dir/out")"
[ "$(cat "$dir/driver-args")" = "--port 4599" ] || fail "the driver was started with '$(cat "$dir/driver-args")', not the port asked for"
ok "a session passes, and the driver is started on the port asked for"

run Darwin '{"value":{"error":"session not created","message":"Allow remote automation"}}'
[ "$status" = 1 ] || fail "an answer without a session exited $status, expected 1"
grep -F "::error::safari: safaridriver gave no session on port 4599: {\"value\":{\"error\":\"session not created\"" "$dir/err" > /dev/null || fail "the error does not say what the driver answered: $(cat "$dir/err")"
ok "an answer without a session fails, saying what the driver answered"

run Darwin '' 0.3
[ "$status" = 1 ] || fail "no answer exited $status, expected 1"
grep -F "no answer" "$dir/err" > /dev/null || fail "the error does not say there was no answer: $(cat "$dir/err")"
ok "no answer fails"

run Linux '{"value":{"sessionId":"abc"}}'
[ "$status" = 1 ] || fail "Linux exited $status, expected 1"
grep -F "::error::safari: Safari exists on macOS only; this system is Linux" "$dir/err" > /dev/null || fail "the error does not name the system: $(cat "$dir/err")"
[ ! -e "$dir/driver-args" ] || fail "the driver was started on a system without Safari"
ok "another system fails before the driver starts"

# --- --warm ------------------------------------------------------------------

# This driver notes its process, and ends by itself when STUB_DIES is set. This curl
# writes down the address asked and refuses the first STUB_REFUSALS requests.
printf '#!/usr/bin/env bash\necho "$$" > "%s/driver-pid"\n[ -z "${STUB_DIES:-}" ] || exit 1\nexec sleep 30\n' "$dir" > "$dir/safaridriver"
cat > "$dir/curl" <<'STUB'
#!/usr/bin/env bash
for last; do :; done
echo "$last" >> "$STUB_ASKED"
[ "$(grep -c . "$STUB_ASKED")" -gt "${STUB_REFUSALS:-0}" ] || exit 7
echo '{"value":{"ready":true}}'
STUB

# warm <expected exit> [VAR=value...]
warm() {
  local want="$1"
  shift
  rm -f "$dir/asked" "$dir/driver-pid"
  status=0
  env SAFARI_SYSTEM=Darwin SAFARI_DRIVER="$dir/safaridriver" SAFARI_CURL="$dir/curl" SAFARI_PORT=4599 \
    SAFARI_ANSWER_PAUSE=0.1 STUB_ASKED="$dir/asked" "$@" bash "$here/check_safari.sh" --warm > "$dir/out" 2> "$dir/err" || status=$?
  [ "$status" = "$want" ] || fail "--warm exited $status, expected $want, for $*: $(cat "$dir/out" "$dir/err")"
}

warm 0 STUB_REFUSALS=2
grep -F "the driver answered after" "$dir/out" > /dev/null || fail "no line that it answered: $(cat "$dir/out")"
[ "$(sort -u "$dir/asked")" = "http://127.0.0.1:4599/status" ] || fail "another address was asked: $(cat "$dir/asked")"
[ "$(grep -c . "$dir/asked")" = 3 ] || fail "the driver was not asked until it answered: $(cat "$dir/asked")"
sleep 0.3
if kill -0 "$(cat "$dir/driver-pid")" 2>/dev/null; then fail "the warmed driver still runs"; fi
ok "--warm asks the status address until the driver answers, and ends the driver"
warm 1 STUB_REFUSALS=100000 SAFARI_WARM_LIMIT=0.5
grep -F "::error::safari: safaridriver on port 4599 did not answer its status address in 0.5 seconds" "$dir/err" > /dev/null || fail "no reason: $(cat "$dir/err")"
ok "a driver that never answers is red with that reason"
warm 1 STUB_DIES=1 STUB_REFUSALS=100000
grep -F "ended before it answered" "$dir/err" > /dev/null || fail "no reason: $(cat "$dir/err")"
ok "a driver that ends by itself is red at once"

echo "check_safari_test: all cases pass"
