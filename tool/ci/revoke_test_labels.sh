#!/usr/bin/env bash
# Takes the test labels off a pull request that gained new commits.
#
# A test label says "run these rows on what is here now". New commits are
# something else, so each request label of tool/labels.json is removed when
# the event carries it, and one comment says which went. With no request label
# present nothing is done. A failed call is passed over with no noise.
#
# Env: REPO    the repository, owner/name
#      PR      the pull request number
#      LABELS  the pull request's label names, a JSON array of text
#      GH_TOKEN is read by gh
#
# Usage: REPO=o/r PR=7 LABELS='["test-base"]' revoke_test_labels.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
requests="$(jq -r '.[] | select(.kind == "request") | .name' "$here/../labels.json")"

gone=""
for label in $requests; do
  if jq -e --arg l "$label" 'index($l) != null' <<< "$LABELS" > /dev/null; then
    gh api "repos/$REPO/issues/$PR/labels/$label" -X DELETE --silent 2> /dev/null || true
    gone="$gone \`$label\`"
  fi
done
[ -n "$gone" ] || exit 0  # passes: no label was taken off, so there is nothing to say
gh api "repos/$REPO/issues/$PR/comments" \
  -f "body=Removed${gone}: new commits were pushed. To run its rows on them, add the label again, then re-run all jobs of the checks run once it has ended." \
  --silent 2> /dev/null || true
