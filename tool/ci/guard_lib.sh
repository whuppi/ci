# shellcheck shell=bash
# The guard of every call into a virtual machine or a phone. What it says is the
# package's code's: where it reaches the step's log, it stands
# between GitHub's ::stop-commands:: and its end, so no line of it is read as a
# workflow command. What the caller captures, pipes or redirects is the caller's.
#
# The log is this shell's output as it was when this file was read, kept as 8 and 9.
exec 8>&2 9>&1

# guarded <command…>: runs it under the guard.
guarded() {
  local out=false err=false
  [ ! /dev/fd/1 -ef /dev/fd/9 ] || out=true
  [ ! /dev/fd/2 -ef /dev/fd/8 ] || err=true
  if [ "$out" = false ] && [ "$err" = false ]; then
    "$@"
    return  # passes: the command's own status
  fi
  (
    token="ci-$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
    # The end is set before the stop is printed, so an ended script leaves none open.
    trap 'printf "\n::%s::\n" "$token" >&9' EXIT
    printf '::stop-commands::%s\n' "$token" >&9
    # Both streams through one, so the runner reads the guest's lines inside the stop.
    [ "$err" = false ] || exec 2>&9
    "$@"
  )
}
