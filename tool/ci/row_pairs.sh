#!/usr/bin/env bash
# Says, for each row that two jobs of a run could run, which of them ran it.
#
# Such a row is a pair of jobs: one on a hosted machine, named as the row, and
# one in a virtual machine, named as the row with ` [VM]` after it
# (actions/switch decides between them). A job ran the row when its row step,
# the step of the job whose name begins with ROW_STEP, ended in success. A row
# step that was skipped, or a job with no such step, did not run it. A row step
# that ended any other way, or has not ended, is red.
#
# Env:
#   JOBS_FILE  a file with the jobs of the run's attempt, a JSON array of the
#              API's job objects
#   ROW_STEP   how the name of the row step begins (default `Run the row`)
#
# Prints one line for each pair, in name order:
#   <verdict><TAB><row><TAB><hosted job ids><TAB><vm job ids>
# with ids joined by commas (`-` for none) and the verdict
#   hosted  the hosted job alone ran the row, green
#   vm      the virtual machine's job alone ran it, green
#   both    both ran it, green
#   none    neither ran it
#   red     a job's row step did not end in success
# A file that holds no array of jobs exits 1.
# Usage: row_pairs.sh
set -euo pipefail

file="${JOBS_FILE:-}"
[ -s "$file" ] && jq -e 'type == "array"' "$file" > /dev/null 2>&1 \
  || { echo "row_pairs: $file holds no JSON array of jobs" >&2; exit 1; }

jq -r --arg step "${ROW_STEP:-Run the row}" --arg mark " [VM]" '
  def ran: [ (.steps // [])[] | select((.name // "") | startswith($step)) ]
    | if length == 0 then "none"
      elif all(.[]; .conclusion == "skipped") then "none"
      elif all(.[]; .conclusion == "success" or .conclusion == "skipped") then "green"
      else "red" end;
  def ids: if length == 0 then "-" else map(.id | tostring) | join(",") end;
  . as $jobs
  | [ $jobs[] | select((.name // "") | endswith($mark)) | .name[0:((.name | length) - ($mark | length))] ] | unique
  | .[] as $row
  | [ $jobs[] | select(.name == $row) ] as $hosted
  | [ $jobs[] | select(.name == $row + $mark) ] as $vm
  | ($hosted | map(ran)) as $h
  | ($vm | map(ran)) as $v
  | (if (($h + $v) | index("red")) != null then "red"
     elif ($h | index("green")) != null and ($v | index("green")) != null then "both"
     elif ($h | index("green")) != null then "hosted"
     elif ($v | index("green")) != null then "vm"
     else "none" end)
  + "\t" + $row + "\t" + ($hosted | ids) + "\t" + ($vm | ids)
' "$file"
