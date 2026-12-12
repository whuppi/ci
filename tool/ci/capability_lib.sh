# shellcheck shell=bash
# The four things every script under actions/ needs, in one place. Sourced,
# never run; a script sources it by the one line that reaches tool/ci from its
# own folder:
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
#                        own check reads (IOS_SIMULATOR_UDID, PREBUILT_CACHE_HIT).
#                        A value of several lines has no environment form, so it
#                        goes to the result file alone.
#
#                        The names are one flat set: a capability's key belongs to
#                        the capability, not to one call of it. So when a row
#                        restores two archives through one capability (an AVD and
#                        an SDK through registry-cache, say), the environment holds
#                        the last answer only. A target that must tell the two apart
#                        reads them from the step outputs of the workflow, as it
#                        does for a value that has several lines.

ci_root() {
  (cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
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
