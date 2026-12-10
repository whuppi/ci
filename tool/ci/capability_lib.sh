# shellcheck shell=bash
# The three things every script under actions/ needs, in one place. Sourced,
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
#   write_result <key> <value>
#                        appends a line to the file RESULT_FILE names, in the
#                        format of GITHUB_OUTPUT: key=value, or
#                        key<<__RESULT_key__ with the lines of a value that has
#                        several, then the delimiter. Does nothing when
#                        RESULT_FILE is unset or empty.

ci_root() {
  (cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
}

as_root() {
  local name="${1:?as_root needs a capability name}_AS_ROOT"
  printf '%s' "${!name-sudo}"
}

write_result() {
  [ -n "${RESULT_FILE:-}" ] || return 0
  case "$2" in
    *$'\n'*) printf '%s<<__RESULT_%s__\n%s\n__RESULT_%s__\n' "$1" "$1" "$2" "$1" >> "$RESULT_FILE" ;;
    *) printf '%s=%s\n' "$1" "$2" >> "$RESULT_FILE" ;;
  esac
}
