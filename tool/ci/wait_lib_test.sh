#!/usr/bin/env bash
# Proves wait_lib.sh offline: clock_nap sleeps the interval or only the time left
# to a deadline, bounded runs a command to its status and ends it at its limit
# (a fraction included), a command that ignores TERM is killed after the grace,
# and follow_file prints a file's bytes in order and returns when its writer
# ends, a leftover process holding the file open included.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# shellcheck source=/dev/null
source "$here/wait_lib.sh"

nap="$(clock_nap 0.1 "$(clock_at 5)")"
awk -v n="$nap" 'BEGIN { exit !(n == 0.1) }' || fail "clock_nap gave $nap for an interval of 0.1 s and a deadline 5 s away"
nap="$(clock_nap 2 "$(clock_at 0.3)")"
awk -v n="$nap" 'BEGIN { exit !(n >= 0 && n <= 0.3) }' || fail "clock_nap gave $nap for a deadline 0.3 s away, want at most 0.3"
ok "clock_nap sleeps the interval, or only the time left when that is less"

left="$(clock_left "$(clock_at 5)")"
awk -v n="$left" 'BEGIN { exit !(n > 4 && n <= 5) }' || fail "clock_left gave $left for a deadline 5 s away"
left="$(clock_left "$(clock_at -5)")"
[ "$left" = 0.000 ] || fail "clock_left gave $left for a deadline in the past, want 0.000"
ok "clock_left gives the seconds to a deadline, and 0 for one already past"

# ── bounded ──
[ "$(bounded 5 true; echo $?)" = 0 ] || fail "bounded of a passing command did not pass"
code=0
bounded 5 false || code=$?
[ "$code" = 1 ] || fail "bounded lost the command's status ($code)"
code=0
out="$(BOUNDED_SUBJECT=demo bounded 0.3 sleep 30 2>&1)" || code=$?
[ "$code" = 124 ] || fail "a command past its limit returned $code, want 124"
grep -F "demo: 'sleep 30' did not end in 0.3 seconds" <<< "$out" > /dev/null ||
  fail "the end of the bounded command did not name the subject: $out"
ok "bounded runs a command to its status, ends it at the limit, and names the subject"

bounded_pid="$dir/bounded.pid"
code=0
bounded 0.3 bash -c "echo \$\$ > '$bounded_pid'; exec sleep 30" || code=$?
[ "$code" = 124 ] || fail "a fractional limit returned $code, want 124"
[ -s "$bounded_pid" ] || fail "the fractional-limit command never started"
kill -0 "$(cat "$bounded_pid")" 2>/dev/null && fail "the command was still alive when bounded returned"
ok "bounded takes a fractional limit and returns with the command gone"

# A command that ignores TERM (and so does the sleep it runs) is killed when
# the grace runs out, and bounded still returns 124.
code=0
bounded 0.5 bash -c "trap '' TERM; echo \$\$ > '$bounded_pid'; while :; do sleep 0.1; done" || code=$?
[ "$code" = 124 ] || fail "a command that ignored TERM returned $code, want 124"
kill -0 "$(cat "$bounded_pid")" 2>/dev/null && fail "a command that ignored TERM was not killed after the grace"
ok "bounded kills a command that ignores TERM once the grace runs out"

# ── wait_until ──
wait_until 5 0.1 true || fail "wait_until of a command that succeeds at once did not pass"
ok "wait_until passes at once when the command succeeds on the first try"

tries="$dir/tries"
printf '0' > "$tries"
wait_until 5 0.05 bash -c "n=\$(cat '$tries'); echo \$((n + 1)) > '$tries'; [ \$((n + 1)) -ge 3 ]" || fail "wait_until did not pass after a few tries"
[ "$(cat "$tries")" = 3 ] || fail "wait_until looked $(cat "$tries") times, want 3"
ok "wait_until looks again after a pause until the command succeeds"

code=0
out="$(WAIT_SUBJECT=demo wait_until 0.3 0.1 false 2>&1)" || code=$?
[ "$code" = 124 ] || fail "wait_until past its limit returned $code, want 124"
grep -F "demo: 'false' did not succeed in 0.3 seconds" <<< "$out" > /dev/null ||
  fail "wait_until did not name the subject and limit: $out"
ok "wait_until ends at its fractional limit with the line and status 124"

# A command that returns a status other than 0 or 1 is a failure of the wait, not
# a wait: it stops at once, returns that status, and prints no expiry line.
stops="$dir/stops"
printf '0' > "$stops"
code=0
out="$(WAIT_SUBJECT=demo wait_until 5 0.05 bash -c "n=\$(cat '$stops'); echo \$((n + 1)) > '$stops'; exit 3" 2>&1)" || code=$?
[ "$code" = 3 ] || fail "wait_until of a command that returns 3 gave $code, want 3"
[ "$(cat "$stops")" = 1 ] || fail "wait_until looked $(cat "$stops") times after a status 3, want 1"
[ -z "$out" ] || fail "wait_until printed a line for a status 3: $out"
ok "wait_until stops at once on a status other than 0 or 1, returns it, and prints no line"

# ── follow_file ──
# The writer writes the file itself. follow_file prints what the file gains, in
# order, and returns once the writer has ended, after its last bytes.
ff_file="$dir/follow.log"
( echo one; sleep 0.2; echo two; printf last ) >> "$ff_file" &
ff_pid=$!
bounded 20 follow_file "$ff_file" "$ff_pid" > "$dir/follow.out" || fail "follow_file did not return after its writer ended"
cmp -s "$dir/follow.out" "$ff_file" || { cat "$dir/follow.out"; fail "follow_file did not print the file in order, its last bytes included"; }
ok "follow_file prints everything the writer wrote, in order, the last bytes just before the exit included"

# A process that outlives the writer and still holds the file open must not keep
# follow_file waiting: it returns when the writer has ended.
ff_held="$dir/follow-held.log"
sleep 30 >> "$ff_held" &
holder_pid=$!
( echo one; echo last ) >> "$ff_held" &
ff_pid=$!
bounded 20 follow_file "$ff_held" "$ff_pid" > "$dir/follow-held.out" || fail "a leftover process holding the file kept follow_file waiting"
kill "$holder_pid" 2>/dev/null || true
cmp -s "$dir/follow-held.out" "$ff_held" || { cat "$dir/follow-held.out"; fail "follow_file lost output with a leftover holder"; }
ok "follow_file returns when its writer ends, even with a leftover process holding the file open"

# A writer that keeps appending while the follower runs: the file grows between
# the follower's size check and its read, and the console copy must still be the
# file, byte for byte, with no byte printed twice.
live="$dir/live.log"
( i=0; while [ "$i" -lt 20000 ]; do echo "line $i padded padded padded padded padded"; i=$((i + 1)); done ) >> "$live" &
live_pid=$!
bounded 20 follow_file "$live" "$live_pid" > "$dir/live.out" || fail "follow_file did not return for a writer that kept writing"
cmp -s "$dir/live.out" "$live" || { fail "the console copy of a growing file is not the file: $(wc -c < "$dir/live.out") bytes printed, $(wc -c < "$live") in the file"; }
ok "follow_file prints a file that grows while it follows, byte for byte"

# A process the command leaves behind holds what it was given. A captured call
# must not wait for it, whether the command was ended or ended by itself.
printf '#!/usr/bin/env bash\necho said\necho aside >&2\n( sleep 20 & )\n[ -z "${HANG:-}" ] || sleep 30\n' > "$dir/leaves.sh"
chmod +x "$dir/leaves.sh"
start=$SECONDS
status=0
out="$(HANG=1 bounded_out 0.5 "$dir/leaves.sh" 2> "$dir/err")" || status=$?
[ $((SECONDS - start)) -lt 10 ] || fail "a captured call that was ended waited for the process left behind"
[ "$status" = 124 ] && [ "$out" = said ] || fail "ended: status $status, output '$out'"
grep -F "aside" "$dir/err" > /dev/null && grep -F "did not end in 0.5 seconds" "$dir/err" > /dev/null || fail "ended: stderr lost: $(cat "$dir/err")"
start=$SECONDS
out="$(bounded_out 30 "$dir/leaves.sh" 2>&1)" || fail "a command that ended by itself failed: $out"
[ $((SECONDS - start)) -lt 10 ] || fail "a captured call waited for the process a finished command left behind"
[ "$out" = "$(printf 'said\naside')" ] || fail "2>&1 on a captured call gave '$out'"
ok "bounded_out gives a captured call the output without waiting for a process left behind"

echo "wait_lib_test: all cases pass"
