# shellcheck shell=bash
# The guard of every call into a virtual machine or a phone. What it says is the
# package's code's: where it reaches the step's log, it stands
# between GitHub's ::stop-commands:: and its end, so no line of it is read as a
# workflow command. What the caller captures, pipes or redirects is the caller's.
#
# The log is this shell's two streams as they were when this file was read. They are
# remembered by what they point at, and no descriptor is kept: a copy of the log held
# open would pass to every process this shell starts, past that process's own redirects,
# and a session that waits for its output to close (ssh) would wait for one that stays.
#
# A stream that cannot be read ends the script, here and at a call: an unknown stream
# must never pass for one that is not the log.

# _guard_id: the device and inode of descriptor 9, by GNU's stat or else BSD's.
_guard_id() {
  local id
  id="$(stat -L -c '%d:%i' /dev/fd/9 2> /dev/null || stat -L -f '%d:%i' /dev/fd/9 2> /dev/null)" || return 1
  case "$id" in
    *[!0-9:-]* | :* | *:) return 1 ;;
    *:*) printf '%s\n' "$id" ;;
    *) return 1 ;;
  esac
}

_guard_lost() {
  echo "::error::guard: what $1 points at cannot be read, so a guest's words could not be told from the step's own" >&2
  exit 1
}

# A stream is looked at as descriptor 9, since the $( ) that reads it has a 1 of its own.
{ exec 9>&1; } 2> /dev/null || _guard_lost "the output"
_guard_out="$(_guard_id)" || _guard_lost "the output"
# No `2> /dev/null` around this one: 9 would then copy /dev/null, not the error stream.
exec 9>&2 || _guard_lost "the error stream"
_guard_err="$(_guard_id)" || _guard_lost "the error stream"
exec 9>&-

# guarded <command…>: runs it under the guard.
guarded() {
  local out=false err=false log=1 id
  # Each stream against both: an error stream led into the log's other one is the log too.
  { exec 9>&1; } 2> /dev/null || _guard_lost "the output"
  id="$(_guard_id)" || _guard_lost "the output"
  case "$id" in "$_guard_out" | "$_guard_err") out=true ;; esac
  exec 9>&2 || _guard_lost "the error stream"
  id="$(_guard_id)" || _guard_lost "the error stream"
  case "$id" in "$_guard_out" | "$_guard_err") err=true ;; esac
  exec 9>&-
  if [ "$out" = false ] && [ "$err" = false ]; then
    "$@"
    return  # passes: the command's own status
  fi
  # the guard's own two lines go to a stream that is the log
  [ "$out" = true ] || log=2
  (
    token="ci-$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
    # The end is set before the stop is printed, so an ended script leaves none open.
    trap 'printf "\n::%s::\n" "$token" >&'"$log" EXIT
    printf '::stop-commands::%s\n' "$token" >&"$log"
    # Both streams through one, so the runner reads the guest's lines inside the stop.
    [ "$err" = false ] || exec 2>&"$log"
    "$@"
  )
}
