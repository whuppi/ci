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
#   list_words <text>    one word per line, split at any whitespace: a list value
#   runner_system        prints the runner's system and architecture, RUNNER_OS and
#                        RUNNER_ARCH in lower case with a hyphen between: the form
#                        an archive's name holds
#   require_throwaway    fails on a runner that is kept after the job, saying why and
#                        what to do. ci installs and deletes on the machine it runs
#                        on, so it runs on GitHub's hosted runners and on runners
#                        started with CI_THROWAWAY=true, and on no other. It is asked
#                        once, at the front (actions/hardware, actions/debug-ssh).
#   run_env_file         prints the env file of the run: the one file actions/row-run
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
#   bounded, clock_at, clock_past, clock_nap, follow_file
#                        the waiting and timing helpers: sourced from
#                        tool/ci/wait_lib.sh, which documents each one
#   walk_values <list> <install_fn> <remove_fn> <value_limit> <remove_limit>
#                        walks a list of values on one machine, one after the
#                        other: for each, <install_fn> then <remove_fn>, inside
#                        a log group of its own. The list is what a row that
#                        walks passes its factor's argument as: values separated
#                        by commas. The two functions are the calling script's;
#                        each takes the value, and <remove_fn> takes also what
#                        <install_fn> printed on its last line (an empty word
#                        when it failed). <value_limit> is the time limit in
#                        seconds (a fraction allowed) for each value, and
#                        <remove_limit> the one for each remove step; both are
#                        required and must be above zero. A remove step that runs
#                        out of its time is recorded "not removed". A value that fails, or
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

source "${BASH_SOURCE[0]%/*}/wait_lib.sh"

ci_root() {
  (cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
}

# list_words <text>: one word per line, split at any whitespace, with no pattern
# expanded. It is the form of every list a row can carry: a row value holds no
# newline, so a list is words separated by spaces, and a list of lines from a
# workflow input keeps working.
list_words() {
  printf '%s' "${1:-}" | tr -s ' \t\r' '\n' | sed '/^$/d'
}

require_throwaway() {
  if [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ] || [ "${CI_THROWAWAY:-}" = true ]; then
    return 0  # passes: the machine is thrown away after the job
  fi
  echo "::error::ci installs and deletes on the machine it runs on, so it runs only on a machine that is thrown away after the job, and this runner does not say it is one. Run each job in a fresh virtual machine or container, its runner started with CI_THROWAWAY=true, as mac-runner does." >&2
  return 1
}

runner_system() {
  printf '%s-%s' "${RUNNER_OS:?}" "${RUNNER_ARCH:?}" | tr '[:upper:]' '[:lower:]'
}

# The free space of the root volume, in whole gigabytes: a walk prints it after
# every value. `df -k` prints 1024-blocks on both BSD and GNU, so the fourth
# field is the available space anywhere.
walk_free_gb() {
  df -k / | awk 'NR == 2 { printf "%d", $4 / 1024 / 1024 }'
}

# walk_entries <list>: one line per value of a walk list. A list is what a row
# that walks passes its factor's argument: values separated by commas, each a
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
  return "$status"  # passes: the status says whether every entry was accepted
}

# walk_values <list> <install_fn> <remove_fn> <value_limit> <remove_limit>: walks
# the values of one list on this machine, one after the other, and reports. See
# the header of this file.
walk_values() {
  # Every name here starts with _walk_: the install and remove steps are the
  # caller's functions, and bash shows them this function's locals, so a plain
  # name (limit, install) would hide the caller's own.
  local _walk_list="$1" _walk_install="$2" _walk_remove="$3"
  local _walk_limit="$4" _walk_remove_limit="$5"
  local _walk_subject="${WALK_SUBJECT:-value}"
  local _walk_rows="" _walk_failed=0 _walk_entries
  local _walk_value _walk_status _walk_result _walk_note _walk_start _walk_seconds _walk_free

  case "$_walk_install$_walk_remove" in
    *[!A-Za-z0-9_]* | '')
      echo "::error::walk: the install and remove steps must be function names" >&2
      return 2
      ;;
  esac
  if ! grep -Eq '^[0-9]+([.][0-9]+)?$' <<< "$_walk_limit" || ! awk -v l="$_walk_limit" 'BEGIN { exit !(l > 0) }'; then
    echo "::error::walk: the value limit is \"$_walk_limit\", not a number of seconds above 0" >&2
    return 2
  fi
  if ! grep -Eq '^[0-9]+([.][0-9]+)?$' <<< "$_walk_remove_limit" || ! awk -v l="$_walk_remove_limit" 'BEGIN { exit !(l > 0) }'; then
    echo "::error::walk: the remove limit is \"$_walk_remove_limit\", not a number of seconds above 0" >&2
    return 2
  fi
  _walk_entries="$(walk_entries "$_walk_list")" || return 2
  [ -n "$_walk_entries" ] || {
    echo "::error::walk: the list names no value, so there is nothing to walk" >&2
    return 2
  }

  while IFS= read -r _walk_value; do
    [ -n "$_walk_value" ] || continue
    echo "::group::$_walk_subject $_walk_value"
    _walk_start=$SECONDS
    _walk_status=0
    bounded "$_walk_limit" "$_walk_install" "$_walk_value" || _walk_status=$?
    _walk_result=ok
    case "$_walk_status" in
      0) ;;
      124) _walk_result="timed out after ${_walk_limit}s" ;;
      *) _walk_result=failed ;;
    esac
    _walk_note=""
    bounded "$_walk_remove_limit" "$_walk_remove" "$_walk_value" "$_walk_status" || _walk_note="not removed"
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

  return "$_walk_failed"  # passes: 1 when a value of the walk failed
}

as_root() {
  local name="${1:?as_root needs a capability name}_AS_ROOT"
  printf '%s' "${!name-sudo}"
}

run_env_file() {
  [ -n "${RUNNER_TEMP:-}" ] && [ -d "$RUNNER_TEMP" ] || return 1
  printf '%s/run-env.sh' "$RUNNER_TEMP"
}

# capability_of <script path>: the folder under actions/capabilities/ that holds
# the script, or status 1 when it is not there. A runner may give an action
# step's path with backslashes (C:\x\actions\capabilities\<name>/<script>), so
# both separators are read as one.
capability_of() {
  local path="${1//\\//}" rest
  case "$path" in
    actions/capabilities/*/* | */actions/capabilities/*/*) rest="${path#*actions/capabilities/}" ;;
    *) return 1 ;;
  esac
  printf '%s' "${rest%%/*}"
}

write_result() {
  [ -n "${RESULT_FILE:-}" ] || return 0  # passes: outside an action there is no result file
  case "$2" in
    *$'\n'*)
      printf '%s<<__RESULT_%s__\n%s\n__RESULT_%s__\n' "$1" "$1" "$2" "$1" >> "$RESULT_FILE"
      return 0  # passes: the result is written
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
  local folder env line
  folder="$(capability_of "${BASH_SOURCE[1]:-}")" || return 0  # passes: a script of no capability has no result for a target
  env="$(run_env_file)" || return 0  # passes: outside a runner there is no environment file, as the comment above says
  line="$(printf 'export %s_%s=%q' \
    "$(printf '%s' "$folder" | tr 'a-z-.' 'A-Z__')" \
    "$(printf '%s' "$1" | tr 'a-z-.' 'A-Z__')" "$2")"
  printf '%s\n' "$line" >> "$env" ||
    echo "write_result: $env took no line, so the make target will not see $1" >&2
}
