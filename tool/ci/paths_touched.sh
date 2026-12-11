#!/usr/bin/env bash
# Decides whether a pull request touched one of the path sets a check names.
#
# The quick list of self-check.yml gives each check the names of its path sets
# as words (`paths: "firefox linux-vm"`), and the job `changes` gives the sets
# the pull request touched as a JSON array of names. The check runs when one of
# its sets is in that array.
#
# Env: PATHS_TOUCHED_SETS    the touched sets, a JSON array of text
#      PATHS_TOUCHED_WANTED  the check's sets, as words
# Writes touched=true or touched=false to the file RESULT_FILE names, and
# prints the decision. Sets that are not a JSON array of text exit 1.
#
# Usage: PATHS_TOUCHED_SETS='["firefox"]' PATHS_TOUCHED_WANTED='firefox linux-vm' paths_touched.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/capability_lib.sh"

sets="${PATHS_TOUCHED_SETS:-[]}"
wanted="${PATHS_TOUCHED_WANTED:-}"
if [ "$(jq -r 'if type == "array" and all(.[]; type == "string") then "ok" else "no" end' <<< "$sets" 2>/dev/null || true)" != ok ]; then
  echo "::error::paths-touched: the touched sets are not a JSON array of text: $sets" >&2
  exit 1
fi

touched=false
for set in $wanted; do
  if jq -e --arg s "$set" 'index($s) != null' <<< "$sets" > /dev/null; then
    touched=true
    echo "paths-touched: the pull request touched $set"
  fi
done
[ "$touched" = true ] || echo "paths-touched: none of '$wanted' was touched; the check does not run"
write_result touched "$touched"
