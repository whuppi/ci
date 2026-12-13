# shellcheck shell=bash
# The things every script under actions/ needs, in one place. Sourced, never
# run; a script sources it by the one line that reaches tool/ci from its own
# folder:
#
#   source "$here/../../../tool/ci/capability_lib.sh"      (a capability)
#   source "$here/../../tool/ci/capability_lib.sh"         (another action)
#
#   ci_root              prints the repository root, found from this file's own
#                        place, so no script counts folder levels itself
#   as_root <CAPABILITY> prints the command prefix for a write that needs root:
#                        the value of <CAPABILITY>_AS_ROOT when that is set (an
#                        empty value runs the write as the caller), else sudo
#   run_env_file         prints the env file of the run: the one file actions/run
#                        sources before the row's make target. It fails, printing
#                        nothing, when RUNNER_TEMP names no folder (an offline
#                        test, or a caller that gave a path that is not there).
#   write_result <key> <value>
#                        appends a line to the file RESULT_FILE names, in the
#                        format of GITHUB_OUTPUT: key=value, or
#                        key<<__RESULT_key__ with the lines of a value that has
#                        several, then the delimiter. Does nothing when
#                        RESULT_FILE is unset or empty.
#
#                        The result also reaches the row's make target: when the
#                        caller is a script of a capability folder and the run has
#                        an env file, one export line for <FOLDER>_<KEY> is
#                        appended to that file — the folder and the key in upper
#                        case, with an underscore for a hyphen or a dot, the form
#                        of the override variables and of the names a capability's
#                        own check reads (a device id, a cache-hit flag).
#                        A value of several lines has no environment form, so it
#                        goes to the result file alone.
#
#                        The names are one flat set: a capability's key belongs to
#                        the capability, not to one call of it. So when a row
#                        restores two archives through one capability, the
#                        environment holds the last answer only. A target that
#                        must tell the two apart reads them from the step outputs
#                        of the workflow, as it does for a value that has several
#                        lines.
#   bounded <seconds> <command> [args…]
#                        runs the command (a function too) with a time limit:
#                        started in the background and ended with TERM and then
#                        KILL — the command and everything it started — when the
#                        seconds run out, returning 124 then. A runner's bash
#                        3.2 holds no timeout command of its own, so this is that
#                        shell's way, and the one definition every script of this
#                        repository uses.
#                        The command's output and status are the caller's. The
#                        line that names the end uses BOUNDED_SUBJECT, or the
#                        word `bounded` when that is unset.
#   walk_values <list> <install_fn> <remove_fn>
#                        walks a list of values on one machine, one after the
#                        other: for each, <install_fn> then <remove_fn>, inside
#                        a log group of its own. The list is what a row that
#                        piles passes its factor's argument as: values separated
#                        by commas. The two functions are the calling script's;
#                        each takes the value, and <remove_fn> takes also what
#                        <install_fn> printed on its last line (an empty word
#                        when it failed). A time limit in seconds applies to each
#                        value only when WALK_VALUE_LIMIT names one; with it
#                        unset the walk sets no clock. A value that fails, or
#                        that runs out of its time, is recorded and the next one
#                        still runs; an error line names it. The table of results
#                        (value, result, seconds, and the free disk after the
#                        value, as information) goes to standard output and, when
#                        GITHUB_STEP_SUMMARY is set, to that file as markdown;
#                        the exit status is 1 when any value failed, else 0.
#                        WALK_SUBJECT names what a value is called in the groups
#                        and the errors (default: value), WALK_TITLE the heading
#                        of the step summary.
#   walk_entries <list>  prints one value per line of a walk list, refusing a
#                        malformed entry with the name of that entry.

ci_root() {
  (cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
}

# The process and everything it started, deepest last.
_bounded_tree() {
  local kid
  echo "$1"
  for kid in $(pgrep -P "$1" 2>/dev/null || true); do
    _bounded_tree "$kid"
  done
}

bounded() {
  local secs="$1" cmd pid deadline status=0 all p
  shift
  cmd="$*"
  "$@" &
  pid=$!
  deadline=$((SECONDS + secs))
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "::error::${BOUNDED_SUBJECT:-bounded}: '$cmd' did not end in $secs seconds" >&2
      all="$(_bounded_tree "$pid")"
      for p in $all; do kill "$p" 2>/dev/null || true; done
      sleep 2
      for p in $all; do kill -9 "$p" 2>/dev/null || true; done
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 0.2
  done
  wait "$pid" || status=$?
  return "$status"
}

# The free space of the root volume, in whole gigabytes: a walk prints it after
# every value. `df -k` prints 1024-blocks on both BSD and GNU, so the fourth
# field is the available space anywhere.
walk_free_gb() {
  df -k / | awk 'NR == 2 { printf "%d", $4 / 1024 / 1024 }'
}

# walk_entries <list>: one line per value of a walk list. A list is what a row
# that piles passes its factor's argument: values separated by commas, each a
# name (letters, digits, . _ + -). A malformed entry is named and the status
# is 1.
walk_entries() {
  local list="${1:-}" entry status=0
  list="${list//$'\n'/}"
  while [ -n "$list" ]; do
    case "$list" in
      *,*) entry="${list%%,*}"; list="${list#*,}" ;;
      *) entry="$list"; list="" ;;
    esac
    [ -n "$entry" ] || continue
    case "$entry" in
      *[!A-Za-z0-9._+-]*)
        echo "::error::walk: \"$entry\" is not a value (letters, digits, . _ + -)" >&2
        status=1
        ;;
      *) printf '%s\n' "$entry" ;;
    esac
  done
  return "$status"
}

# walk_values <list> <install_fn> <remove_fn>: walks the values of one list on
# this machine, one after the other, and reports. See the header of this file.
walk_values() {
  # Every name here starts with _walk_: the install and remove steps are the
  # caller's functions, and bash shows them this function's locals, so a plain
  # name (limit, install) would hide the caller's own.
  local _walk_list="$1" _walk_install="$2" _walk_remove="$3"
  local _walk_subject="${WALK_SUBJECT:-value}"
  local _walk_limit="${WALK_VALUE_LIMIT:-}"
  local _walk_rows="" _walk_failed=0 _walk_entries
  local _walk_value _walk_status _walk_result _walk_note _walk_start _walk_seconds _walk_free

  case "$_walk_install$_walk_remove" in
    *[!A-Za-z0-9_]* | '')
      echo "::error::walk: the install and remove steps must be function names" >&2
      return 2
      ;;
  esac
  if [ -n "$_walk_limit" ] && [ "${_walk_limit//[0-9]/}" != "" ]; then
    echo "::error::walk: WALK_VALUE_LIMIT is \"$_walk_limit\", not a number of seconds" >&2
    return 2
  fi
  _walk_entries="$(walk_entries "$_walk_list")" || return 2
  [ -n "$_walk_entries" ] || {
    echo "walk: the list names no value; nothing to walk"
    return 0
  }

  while IFS= read -r _walk_value; do
    [ -n "$_walk_value" ] || continue
    echo "::group::$_walk_subject $_walk_value"
    _walk_start=$SECONDS
    _walk_status=0
    if [ -n "$_walk_limit" ] && [ "$_walk_limit" -gt 0 ]; then
      bounded "$_walk_limit" "$_walk_install" "$_walk_value" || _walk_status=$?
    else
      "$_walk_install" "$_walk_value" || _walk_status=$?
    fi
    _walk_result=ok
    case "$_walk_status" in
      0) ;;
      124) _walk_result="timed out after ${_walk_limit}s" ;;
      *) _walk_result=failed ;;
    esac
    _walk_note=""
    "$_walk_remove" "$_walk_value" "$_walk_status" || _walk_note="not removed"
    _walk_seconds=$((SECONDS - _walk_start))
    _walk_free="$(walk_free_gb)"
    [ -n "$_walk_note" ] && _walk_result="$_walk_result, $_walk_note"
    [ "$_walk_result" = ok ] ||
      echo "::error::$_walk_subject $_walk_value: $_walk_result" >&2
    echo "::endgroup::"
    [ "$_walk_result" = ok ] || _walk_failed=1
    _walk_rows="$_walk_rows$_walk_value"$'\t'"$_walk_result"$'\t'"$_walk_seconds"$'\t'"$_walk_free"$'\n'
  done <<<"$_walk_entries"

  printf '\n%-16s %-46s %8s %8s\n' "$_walk_subject" result seconds "free_gb"
  while IFS=$'\t' read -r _walk_value _walk_result _walk_seconds _walk_free; do
    [ -n "$_walk_value" ] || continue
    printf '%-16s %-46s %8s %8s\n' "$_walk_value" "$_walk_result" "$_walk_seconds" "$_walk_free"
  done <<<"$_walk_rows"

  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
      echo "### ${WALK_TITLE:-Values walked on one machine}"
      echo
      echo "| $_walk_subject | result | seconds | free_gb |"
      echo "| --- | --- | --- | --- |"
      while IFS=$'\t' read -r _walk_value _walk_result _walk_seconds _walk_free; do
        [ -n "$_walk_value" ] || continue
        echo "| $_walk_value | $_walk_result | $_walk_seconds | $_walk_free |"
      done <<<"$_walk_rows"
    } >> "$GITHUB_STEP_SUMMARY"
  fi

  return "$_walk_failed"
}

as_root() {
  local name="${1:?as_root needs a capability name}_AS_ROOT"
  printf '%s' "${!name-sudo}"
}

run_env_file() {
  [ -n "${RUNNER_TEMP:-}" ] && [ -d "$RUNNER_TEMP" ] || return 1
  printf '%s/run-env.sh' "$RUNNER_TEMP"
}

write_result() {
  [ -n "${RESULT_FILE:-}" ] || return 0
  case "$2" in
    *$'\n'*)
      printf '%s<<__RESULT_%s__\n%s\n__RESULT_%s__\n' "$1" "$1" "$2" "$1" >> "$RESULT_FILE"
      return 0
      ;;
    *) printf '%s=%s\n' "$1" "$2" >> "$RESULT_FILE" ;;
  esac
  # The same result in the environment of the row's make target. BASH_SOURCE[1]
  # is the script that called this one, and the folder of it under
  # actions/capabilities/ names the variable, given as an absolute path by an
  # action step or a relative one by a workflow. Another caller (another action,
  # a script of tool/ci) has no result for a target. A file that cannot be
  # written is named and never fails the capability: the result reached the
  # workflow, and a target that cannot see it says so itself.
  local caller folder env line
  caller="${BASH_SOURCE[1]:-}"
  case "$caller" in
    actions/capabilities/*/* | */actions/capabilities/*/*) folder="${caller#*actions/capabilities/}" ;;
    *) return 0 ;;
  esac
  env="$(run_env_file)" || return 0
  line="$(printf 'export %s_%s=%q' \
    "$(printf '%s' "${folder%%/*}" | tr 'a-z-.' 'A-Z__')" \
    "$(printf '%s' "$1" | tr 'a-z-.' 'A-Z__')" "$2")"
  printf '%s\n' "$line" >> "$env" ||
    echo "write_result: $env took no line, so the make target will not see $1" >&2
}
