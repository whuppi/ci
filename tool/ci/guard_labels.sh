#!/usr/bin/env bash
# Takes a label off where it cannot act, with one comment that says what the
# label is for, read from tool/labels.json. A label is taken off when it was
# set on the kind of object it does not apply to (its target), or when a
# person set a label its machine owns (its setter is machine). Any other label
# stays. A failed call is a warning: the guard never blocks a label.
#
# Env: REPO         the repository, owner/name
#      NUMBER       the issue or pull request number
#      OBJECT       issue or pull-request: what the label was added to
#      LABEL        the label that was added
#      SENDER_TYPE  the event's sender type: Bot or User
#      GH_TOKEN is read by gh
#
# Usage: REPO=o/r NUMBER=7 OBJECT=pull-request LABEL=bug SENDER_TYPE=User guard_labels.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
entry="$(jq -c --arg n "$LABEL" '.[] | select(.name == $n)' "$here/../labels.json")"
[ -n "$entry" ] || exit 0  # passes: a label the table does not name is not guarded
target="$(jq -r '.target' <<< "$entry")"
setter="$(jq -r '.setter' <<< "$entry")"
description="$(jq -r '.description' <<< "$entry")"

reason=""
if [ "$target" != both ] && [ "$target" != "$OBJECT" ]; then
  reason="it applies to ${target/-/ }s, and this is ${OBJECT/-/ }"
elif [ "$setter" = machine ] && [ "$SENDER_TYPE" != Bot ]; then
  reason="a person does not set it, the workflows do"
fi
[ -n "$reason" ] || exit 0  # passes: the label is allowed where it was set

gh api -X DELETE "repos/$REPO/issues/$NUMBER/labels/$LABEL" --silent 2> /dev/null \
  || echo "::warning::guard-labels: label $LABEL could not be taken off $NUMBER" >&2
gh api "repos/$REPO/issues/$NUMBER/comments" \
  -f body="Removed \`$LABEL\`: $reason. The label is for this: $description." \
  --silent 2> /dev/null \
  || echo "::warning::guard-labels: the comment on $NUMBER could not be posted" >&2
