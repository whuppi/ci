# shellcheck shell=bash
# The waiting and timing helpers the capability scripts share: the clock in
# seconds with milliseconds, a sleep that stops at a deadline, a command with a
# time limit, and the copy of a log file to the console while its writer runs.
# capability_lib.sh sources it; a script that needs only these may source it
# alone, by the same folder path, never run it.
#
#   clock_at [<add>]              the clock plus <add> seconds, as a deadline
#   clock_past <now> <deadline>   succeeds once <now> has reached <deadline>
#   clock_nap <interval> <deadline>
#                                 the seconds to sleep before the next look: the
#                                 interval, or the time left when that is shorter
#   clock_left <deadline>         the seconds from now to a deadline, never below 0
#   bounded <seconds> <command> [args…]
#                                 runs the command (a function too) with a time
#                                 limit: started in the background and ended with
#                                 TERM and then KILL — the command and everything
#                                 it started — when the seconds run out, returning
#                                 124 then. The limit may be a fraction. After TERM
#                                 the processes get one second to end and return
#                                 at once when they have; KILL goes only to those
#                                 still alive. A runner's bash 3.2 holds no timeout
#                                 command of its own, so this is that shell's way,
#                                 and the one definition every script of this
#                                 repository uses. With BOUNDED_GROUP=1 the
#                                 command gets a process group of its own and
#                                 the whole group ends too, so that a process it
#                                 left behind, which is no child any more, ends
#                                 with it.
#                                 The command's output and status are the caller's.
#                                 The line that names the end uses BOUNDED_SUBJECT,
#                                 or the word `bounded` when that is unset.
#   bounded_out <seconds> <command> [args…]
#                                 bounded, for a call whose output is captured:
#                                 $(bounded_out …), never $(bounded …). The
#                                 command writes to files, printed when it has
#                                 ended, so a process it leaves behind holds a
#                                 file and not the caller's pipe, which a
#                                 captured call would wait on for as long as the
#                                 process lives. stdout comes out first, then
#                                 stderr, each whole; nothing is shown until the
#                                 command has ended.
#   wait_until <limit> <pause> <command…>
#                                 runs the command (its output discarded) and reads
#                                 its status: 0 is done and returns 0; 1 is not yet,
#                                 and it looks again after <pause> seconds; any other
#                                 status returns at once, as it is, with no line
#                                 printed (the command prints its own). When <limit>
#                                 seconds pass while the status is still 1, prints
#                                 `::error::<WAIT_SUBJECT or wait>: '<command>' did
#                                 not succeed in N seconds` and returns 124. Both
#                                 limits are seconds and may be fractions.
#   follow_file <file> <pid>      prints the bytes that <file> gains while <pid>
#                                 runs, in order, and returns once <pid> has ended,
#                                 after the last of them. The writer writes the
#                                 file itself, never a pipe.

# Bash 3.2 has no float arithmetic and BSD date no %N, so perl (on every runner)
# reads the time, and awk compares and adds the seconds.
clock_at() {
  perl -MTime::HiRes=time -e 'printf "%.3f\n", time + shift' "${1:-0}"
}

clock_past() {
  awk -v n="$1" -v d="$2" 'BEGIN { exit !(n >= d) }'
}

clock_nap() {
  awk -v i="$1" -v d="$2" -v n="$(clock_at)" 'BEGIN { r = d - n; if (r < 0) r = 0; printf "%.3f\n", (i < r ? i : r) }'
}

clock_left() {
  awk -v d="$1" -v n="$(clock_at)" 'BEGIN { r = d - n; if (r < 0) r = 0; printf "%.3f\n", r }'
}

# The process and everything it started, deepest last.
_bounded_tree() {
  local kid
  echo "$1"
  for kid in $(pgrep -P "$1" 2>/dev/null || true); do
    _bounded_tree "$kid"
  done
}

# _bounded_gone <pids> <deadline>: polls until none of the pids is alive, or
# until the deadline passes.
_bounded_gone() {
  local p alive
  while :; do
    alive=""
    for p in $1; do kill -0 "$p" 2>/dev/null && alive=1; done
    [ -z "$alive" ] && return 0  # passes: every process ended
    clock_past "$(clock_at)" "$2" && return 0  # passes: the deadline passed, and the caller ends what is left
    sleep 0.05
  done
}

# The seconds a process gets after TERM to clean up before KILL forces it: a
# command that traps TERM to remove its own files needs a moment to do so.
_BOUNDED_GRACE=1

bounded() {
  local secs="$1" cmd pid deadline status=0 all p
  shift
  cmd="$*"
  # `set -m` starts a background command in a process group of its own.
  [ "${BOUNDED_GROUP:-}" != 1 ] || set -m
  "$@" &
  pid=$!
  [ "${BOUNDED_GROUP:-}" != 1 ] || set +m
  deadline="$(clock_at "$secs")"
  while kill -0 "$pid" 2>/dev/null; do
    if clock_past "$(clock_at)" "$deadline"; then
      echo "::error::${BOUNDED_SUBJECT:-bounded}: '$cmd' did not end in $secs seconds" >&2
      all="$(_bounded_tree "$pid")"
      for p in $all; do kill "$p" 2>/dev/null || true; done
      [ "${BOUNDED_GROUP:-}" != 1 ] || kill -TERM -- "-$pid" 2>/dev/null || true
      _bounded_gone "$all" "$(clock_at "$_BOUNDED_GRACE")"
      for p in $all; do
        if kill -0 "$p" 2>/dev/null; then kill -9 "$p" 2>/dev/null || true; fi
      done
      [ "${BOUNDED_GROUP:-}" != 1 ] || kill -9 -- "-$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 0.05
  done
  wait "$pid" || status=$?
  return "$status"  # passes: the status of the command that was waited for
}

bounded_out() {
  local limit="$1"
  local files status=0
  shift
  files="$(mktemp -d "${TMPDIR:-/tmp}/bounded.XXXXXX")" || return 1
  bounded "$limit" "$@" > "$files/out" 2> "$files/err" || status=$?
  cat "$files/out"
  cat "$files/err" >&2
  rm -rf "${files:?}"
  return "$status"  # passes: the status of the command that was run
}

# wait_until <limit> <pause> <command…>: see the header.
wait_until() {
  local secs="$1" pause="$2" cmd deadline status
  shift 2
  cmd="$*"
  deadline="$(clock_at "$secs")"
  while :; do
    status=0
    "$@" > /dev/null 2>&1 || status=$?
    [ "$status" = 0 ] && return 0  # passes: the look succeeded
    [ "$status" = 1 ] || return "$status"
    if clock_past "$(clock_at)" "$deadline"; then
      echo "::error::${WAIT_SUBJECT:-wait}: '$cmd' did not succeed in $secs seconds" >&2
      return 124
    fi
    sleep "$(clock_nap "$pause" "$deadline")"
  done
}

# follow_file <file> <pid>: see the header. A process that outlives the writer
# and still holds the file open cannot keep this waiting.
follow_file() {
  local file="$1" pid="$2" off=0 size
  while :; do
    size="$(wc -c < "$file" 2>/dev/null | tr -d ' ')"
    size="${size:-0}"
    if [ "$size" -gt "$off" ]; then head -c "$((size - off))" < <(tail -c +"$((off + 1))" "$file"); off="$size"; fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  size="$(wc -c < "$file" 2>/dev/null | tr -d ' ')"
  size="${size:-0}"
  if [ "$size" -gt "$off" ]; then head -c "$((size - off))" < <(tail -c +"$((off + 1))" "$file"); fi
}
