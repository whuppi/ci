#!/usr/bin/env bash
# Reads which job of a pair this one is, and names the claim of the pair's row.
#
# A row that may run on a hosted machine or in a virtual machine is two jobs of
# one run. The row of the hosted machine carries `machine: hosted`; the row of
# the virtual machine carries `machine: vm` and `pair`, the name of the hosted
# row. A row with neither is no pair and always runs.
#
# The claim is an artifact of the run. Its name holds the run's attempt, so a
# claim of an earlier attempt never ends a job of this one, and a checksum of
# the hosted row's name, which both jobs of a pair know.
#
# Env: INPUTS_ROW, the row as JSON; RUN_ATTEMPT, the run's attempt.
# Results, written to the file RESULT_FILE names: `machine` (hosted, vm or
# empty), `partner` (the hosted row's name, for the vm job) and `claim`.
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
case "$machine" in
  hosted) of="$(field name)" ;;
  vm) of="$(field pair)" ;;
  "") of="" ;;
  *) echo "::error::switch: the row's machine is hosted or vm, not '$machine'" >&2; exit 1 ;;
esac
if [ -n "$machine" ] && [ -z "$of" ]; then
  echo "::error::switch: a $machine row names no row to claim: the hosted row has a name, the vm row a pair" >&2
  exit 1
fi
attempt="${RUN_ATTEMPT:-1}"
case "$attempt" in
  "" | *[!0-9]*) echo "::error::switch: the run's attempt is a number, not '$attempt'" >&2; exit 1 ;;
esac
write_result machine "$machine"
write_result partner "$of"
write_result claim "row-claim-$attempt-$(printf '%s' "$of" | cksum | cut -d' ' -f1)"
