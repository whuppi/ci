# shellcheck shell=bash
# The iOS versions x86Sim runs for a row, and the refusal of every other. Sourced, never run.
#
#   x86sim_runtime <asked>   prints the version to boot, or says on standard error why
#                            there is none and returns 1. Empty and `newest` are the
#                            newest version the pinned x86Sim release was proven with.
#
# 26.2, 15.4 and 15.5 are named apart: on the pinned release the first program of the
# phone dies with signal 11 before it boots, so a row that asks for one of them would
# wait for nothing.

X86SIM_NEWEST_RUNTIME=27.2

x86sim_runtime() {
  local asked="${1:-}"
  case "$asked" in
    "" | newest) printf '%s\n' "$X86SIM_NEWEST_RUNTIME" ;;
    26.5 | 26.3.1) printf '%s\n' "$asked" ;;
    26.2 | 15.4 | 15.5)
      echo "::error::x86sim: iOS $asked crashes at boot on x86Sim; a row for it runs on a hosted Mac" >&2
      return 1
      ;;
    *)
      local newer='^27\.[0-9]+(\.[0-9]+)?$'
      if [[ "$asked" =~ $newer ]]; then
        printf '%s\n' "$asked"
      else
        echo "::error::x86sim: runtime '$asked' is not accepted; accepted: newest ($X86SIM_NEWEST_RUNTIME), 27.x, 26.5, 26.3.1" >&2
        return 1
      fi
      ;;
  esac
}
