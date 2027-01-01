#!/usr/bin/env bash
# Reads which job of a pair this one is, and names the claim of the pair's row.
#
# A row that may run on a hosted machine or in a virtual machine is two jobs of
# one run, and each row says which it is in `machine`: `hosted`, the job on the
# hosted machine; `vm`, the virtual machine's job that waits for the hosted one
# and claims the row; `vm-required`, the virtual machine's job that always runs
# the row, beside a hosted job that runs it too when it gets a machine. One row
# of a pair has the row's own name, and the other, whose name carries a mark,
# names it in `pair`. A row with no `machine` is no pair and always runs.
#
# The claim is an artifact of the run. Its name holds the run's attempt, so a
# claim of an earlier attempt never ends a job of this one, and a checksum of
# the row's own name, which both jobs of a pair know.
#
# Env: INPUTS_ROW, the row as JSON; RUN_ATTEMPT, the run's attempt.
# Results, written to the file RESULT_FILE names: `machine` (hosted, vm,
# vm-required or empty), `partner` (the hosted row's name, for the vm job that
# waits for it) and `claim`.
# Usage: claim_name.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

row="${INPUTS_ROW:-}"
# field <key>: the row's value as text, empty when there is none.
field() {
  jq -j --arg k "$1" 'if type == "object" then (.[$k] // "" | tostring) else "" end' <<< "$row" 2>/dev/null || true
}

machine="$(field machine)"
partner=""
case "$machine" in
  hosted)
    of="$(field pair)"
    of="${of:-$(field name)}"
    ;;
  vm)
    of="$(field pair)"
    partner="$of"
    ;;
  vm-required) of="$(field name)" ;;
  "") of="" ;;
  *) echo "::error::switch: the row's machine is hosted, vm or vm-required, not '$machine'" >&2; exit 1 ;;
esac
if [ -n "$machine" ] && [ -z "$of" ]; then
  echo "::error::switch: a $machine row names no row to claim: the vm row has a pair, every other a name" >&2
  exit 1
fi
attempt="${RUN_ATTEMPT:-1}"
case "$attempt" in
  "" | *[!0-9]*) echo "::error::switch: the run's attempt is a number, not '$attempt'" >&2; exit 1 ;;
esac
write_result machine "$machine"
write_result partner "$partner"
write_result claim "row-claim-$attempt-$(printf '%s' "$of" | cksum | cut -d' ' -f1)"
