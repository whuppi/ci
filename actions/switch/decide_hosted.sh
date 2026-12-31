#!/usr/bin/env bash
# Decides whether the hosted job of a pair runs its row: it runs unless the
# virtual machine's job has claimed the row in this attempt.
#
# Env: CLAIMS, the number of artifacts of the run that carry the claim's name,
# as the API answered. Anything but a whole number above 0 (an empty answer, an
# error's text, 0) means no claim was seen, and the job runs: a row that runs
# twice is judged twice, a row that runs nowhere proves nothing.
#
# Prints `run` or `leave`, a tab and the reason.
# Usage: decide_hosted.sh
set -euo pipefail

claims="${CLAIMS:-}"
case "$claims" in
  "" | *[!0-9]*) printf 'run\tthe claims of the run could not be read, and a doubt means the row runs here\n' ;;
  0) printf 'run\tno virtual machine has claimed the row in this attempt\n' ;;
  *) printf 'leave\tthe virtual machine has claimed the row in this attempt and runs it\n' ;;
esac
