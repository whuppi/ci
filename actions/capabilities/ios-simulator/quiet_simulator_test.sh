#!/usr/bin/env bash
# Tests: quiet_simulator.sh wait_simulator.sh
# Proves both offline: the overrides of a device that has not booted, the check
# after the boot and the wait for two quick answers in a row, with stubs of
# xcrun and plutil. Covers: a list of labels in, the store out, byte for byte;
# the shipped list names no label twice; an empty list and a missing udid are
# refused; a store that holds the labels and no daemon running passes the check
# silently; a missing store, one that is not a property list, one that lost a
# label, a daemon that runs and a list of jobs that fails are each named, and
# the wait goes on; two quick answers end the wait; a slow answer between two
# quick ones starts the count again; a Mac that stays slow fails by name at
# IOS_SIMULATOR_READY_LIMIT; a call that never ends is ended at
# IOS_SIMULATOR_COMMAND_LIMIT and does not count.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the overrides ----------------------------------------------------------

printf '# a comment\n\ncom.apple.one   # why one\ncom.apple.two\n' > "$dir/list.txt"
quiet() {
  status=0
  env IOS_SIMULATOR_STORE_ROOT="$dir/stores" IOS_SIMULATOR_SERVICES="$dir/list.txt" "$@" > "$dir/out" 2> "$dir/err" || status=$?
}
quiet bash "$here/quiet_simulator.sh" UDID-1
[ "$status" = 0 ] || fail "writing exited $status: $(cat "$dir/err")"
file="$dir/stores/com.apple.CoreSimulator.SimDevice.UDID-1/disabled.plist"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
  '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
  '<plist version="1.0">' '<dict>' \
  $'\t<key>com.apple.one</key>' $'\t<true/>' $'\t<key>com.apple.two</key>' $'\t<true/>' \
  '</dict>' '</plist>' > "$dir/expected.plist"
cmp "$file" "$dir/expected.plist" || fail "the store is not the expected one: $(cat "$file")"
grep -F '2 daemons written off' "$dir/out" > /dev/null || fail "the count is not said: $(cat "$dir/out")"
printf '# only a comment\n' > "$dir/empty.txt"
quiet IOS_SIMULATOR_SERVICES="$dir/empty.txt" bash "$here/quiet_simulator.sh" UDID-2
[ "$status" = 1 ] || fail "an empty list exited $status, expected 1"
quiet bash "$here/quiet_simulator.sh"
[ "$status" = 1 ] || fail "no udid exited $status, expected 1"
twice="$(awk '!/^#/ && NF { print $1 }' "$here/quiet_services.txt" | sort | uniq -d)"
[ -z "$twice" ] || fail "quiet_services.txt names twice: $twice"
ok "a list of labels in, the store out; an empty list and no udid are refused; the shipped list names no label twice"

# --- the wait ---------------------------------------------------------------

# The stub answers as the words of $STATE/answers say, one a call: quick, slow or hang.
cat > "$dir/bin/plutil" <<'STUB'
#!/usr/bin/env bash
# `plutil -convert xml1 -o - <file>`: prints the file; refuses one that says so.
grep -q 'not a plist' "$5" && exit 1
cat "$5"
STUB
cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
if [ "$2" = spawn ]; then
  echo "after $(cat "$STATE/calls" 2>/dev/null || echo 0) answers" > "$STATE/spawned"
  [ -f "$STATE/jobs" ] || exit 1
  cat "$STATE/jobs"
  # As launchctl inside the simulator does: a process that keeps the output open.
  [ -z "${HOLD:-}" ] || ( sleep 20 & )
  exit
fi
n="$(cat "$STATE/calls" 2>/dev/null || echo 0)"
n=$((n + 1))
echo "$n" > "$STATE/calls"
word="$(awk -v n="$n" 'NR == n { print } END { if (NR < n) print last } { last = $0 }' "$STATE/answers")"
case "$word" in
  quick) ;;
  slow) sleep 1.5 ;;
  hang) exec sleep 30 ;;
esac
echo '{}'
STUB
chmod +x "$dir/bin/xcrun" "$dir/bin/plutil"

# wait_for <answers...>: runs the wait of device UDID-1 with those answers and
# short limits. JOBS is the device's `launchctl list` (none: the call fails).
wait_for() {
  rm -rf "${dir:?}/state"
  mkdir -p "$dir/state"
  printf '%s\n' "$@" > "$dir/state/answers"
  [ -z "${JOBS-$idle}" ] || printf '%s\n' "${JOBS-$idle}" > "$dir/state/jobs"
  status=0
  env PATH="$dir/bin:$PATH" STATE="$dir/state" HOLD="${HOLD:-}" IOS_SIMULATOR_STORE_ROOT="$dir/stores" IOS_SIMULATOR_SERVICES="$dir/list.txt" \
    IOS_SIMULATOR_ANSWER_LIMIT=1 IOS_SIMULATOR_READY_LIMIT="${READY:-20}" \
    IOS_SIMULATOR_READY_PAUSE=0.1 IOS_SIMULATOR_COMMAND_LIMIT="${COMMAND:-5}" \
    bash "$here/wait_simulator.sh" UDID-1 "${RUNTIME-27.0}" > "$dir/out" 2> "$dir/err" || status=$?
}
idle=$'PID\tStatus\tLabel\n-\t0\tcom.apple.one\n312\t0\tcom.apple.other'

wait_for quick quick
[ "$status" = 0 ] || fail "two quick answers exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/state/calls")" = 2 ] || fail "two quick answers took $(cat "$dir/state/calls") calls"
ok "two quick answers in a row end the wait"
[ ! -s "$dir/err" ] || fail "a store that holds and no daemon running said: $(cat "$dir/err")"
ok "a store that holds the labels and no daemon running passes the check silently"

# named <text>: the check said it, and the wait went on to its two answers.
named() {
  [ "$status" = 0 ] || fail "'$1' ended the script with $status: $(cat "$dir/err")"
  grep -F -- "$1" "$dir/err" > /dev/null || fail "not named: '$1', said: $(cat "$dir/err")"
  [ "$(cat "$dir/state/calls")" = 2 ] || fail "'$1': the wait did not go on"
}
JOBS=$'PID\tStatus\tLabel\n88\t0\tcom.apple.two' wait_for quick quick
named "these run although written off: com.apple.two"
JOBS='' wait_for quick quick
named "the device's jobs could not be listed"
start=$SECONDS
HOLD=1 wait_for quick quick
[ "$status" = 0 ] || fail "a job list held open ended the script with $status: $(cat "$dir/err")"
[ $((SECONDS - start)) -lt 10 ] || fail "the check waited for the process that held the job list open"
ok "a job list that a process of the simulator holds open does not hold the check"
cp "$file" "$dir/kept.plist"
awk '/com.apple.two/ { getline; next } { print }' "$dir/kept.plist" > "$file"
wait_for quick quick
named "no longer holds these as off: com.apple.two"
echo 'not a plist' > "$file"
wait_for quick quick
named "is not a property list"
rm "$file"
wait_for quick quick
named "the device keeps its overrides elsewhere"
cp "$dir/kept.plist" "$file"
ok "a running daemon, a failed list, a lost label, another format and a missing store are each named, and the wait goes on"

wait_for quick slow quick
[ "$(cat "$dir/state/spawned")" = "after 4 answers" ] || fail "the device's jobs were asked for on a Mac still busy: $(cat "$dir/state/spawned")"
ok "the device's jobs are asked for once the Mac answers quickly, not before"

rm "$file"
for v in 18.6 ''; do
  JOBS='' RUNTIME="$v" wait_for slow quick quick
  [ "$status" = 0 ] && [ ! -s "$dir/err" ] || fail "'$v': the daemons of iOS 27 were checked: $status $(cat "$dir/err")"
  [ "$(cat "$dir/state/calls")" = 3 ] || fail "'$v': the Mac was not waited for: $(cat "$dir/state/calls") calls"
  [ ! -e "$dir/state/spawned" ] || fail "'$v': the device was asked for its jobs"
done
cp "$dir/kept.plist" "$file"
ok "an older iOS, and a device of an unnamed one, is waited for without a word about the daemons"

wait_for quick slow quick quick
[ "$status" = 0 ] || fail "a slow answer between quick ones exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/state/calls")" = 4 ] || fail "the count did not start again after a slow answer: $(cat "$dir/state/calls") calls"
ok "a slow answer starts the count again"

COMMAND=1 wait_for hang quick quick
[ "$status" = 0 ] || fail "a hung call then quick ones exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/state/calls")" = 3 ] || fail "a hung call counted: $(cat "$dir/state/calls") calls"
ok "a call that never ends is ended at IOS_SIMULATOR_COMMAND_LIMIT and does not count"

READY=3 wait_for slow
[ "$status" = 1 ] || fail "a Mac that stays slow exited $status, expected 1"
grep -F "did not answer 'simctl list runtimes' within 1 seconds twice in a row" "$dir/err" > /dev/null || fail "the wait is not named: $(cat "$dir/err")"
ok "a Mac that stays slow fails by name at IOS_SIMULATOR_READY_LIMIT"

echo "quiet_simulator_test: all cases pass"
