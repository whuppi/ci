#!/usr/bin/env bash
# Asks the API for the hosted job of this job's row until decide_vm.sh says run,
# leave or skip, and writes whether the virtual machine's job runs the row.
#
# Env: REPOSITORY (owner/name), RUN_ID, RUN_ATTEMPT, PARTNER (the hosted row's
# name), REQUIRED (true for the job that always runs the row), EVENT and
# HEAD_REPO (a pull request whose head is another repository is a fork's),
# CLAIM_FILE (the file the claim is written to when this job
# runs the row; the action uploads it), GH_TOKEN for the gh command, which is
# $GH (default gh). SWITCH_LOOKS is the most looks at the hosted job (default
# 60); when they are used up the job runs the row.
# Results, written to the file RESULT_FILE names: `run`, true or false, and
# `claim`, true when the claim file was written.
# Usage: ask_vm.sh
: "${SWITCH_PAUSE:=10}"   # seconds between two looks at the hosted job
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

gh_command="${GH:-gh}"
pause="$SWITCH_PAUSE"
looks="${SWITCH_LOOKS:-60}"
fork=false
if [ "${EVENT:-}" = pull_request ] && [ "${HEAD_REPO:-}" != "${REPOSITORY:-}" ]; then fork=true; fi
jobs="$(mktemp)"
trap 'rm -f "$jobs"' EXIT

word=run
why="the hosted job was looked for $looks times, and a doubt means the row runs here"
look=0
while [ "$look" -lt "$looks" ]; do
  look=$((look + 1))
  $gh_command api "repos/${REPOSITORY:-}/actions/runs/${RUN_ID:-}/attempts/${RUN_ATTEMPT:-1}/jobs?per_page=100" --paginate --jq '.jobs[]' 2>/dev/null \
    | jq -s '.' > "$jobs" 2>/dev/null || : > "$jobs"
  IFS=$'\t' read -r answer reason <<< "$(JOBS_FILE="$jobs" NOW="$(date +%s)" FORK="$fork" bash "$here/decide_vm.sh")"
  if [ "$answer" != wait ]; then
    word="$answer"
    why="$reason"
    break
  fi
  echo "switch: $reason"
  sleep "$pause"
done

case "$word" in
  leave | skip)
    echo "switch: this job leaves the row: $why"
    write_result run false
    write_result claim false
    ;;
  always)
    echo "switch: this job runs the row in the virtual machine and claims nothing: $why"
    write_result run true
    write_result claim false
    ;;
  *)
    echo "switch: this job claims the row and runs it in the virtual machine: $why"
    mkdir -p "$(dirname "${CLAIM_FILE:?switch: CLAIM_FILE is not set}")"
    printf '%s\n' "${PARTNER:-}" > "$CLAIM_FILE"
    write_result run true
    write_result claim true
    ;;
esac
