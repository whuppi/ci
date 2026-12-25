#!/usr/bin/env bash
# Assigns one maintainer to the issue or pull request of the current event.
#
# An issue event carries its number under ISSUE_NUM and a pull request event
# under PR_NUM; the right one is picked from EVENT_NAME. An empty ASSIGNEE
# means the caller named no one and nothing is assigned. A failed call (the
# assignee cannot be reached) is passed over with no noise.
#
# Env: REPO       the repository, owner/name
#      EVENT_NAME the GitHub event, issues or a pull request event
#      ISSUE_NUM  the issue number of an issues event
#      PR_NUM     the pull request number of a pull request event
#      ASSIGNEE   the GitHub login to assign; empty assigns no one
#      GH_TOKEN   is read by gh
#
# Usage: REPO=o/r EVENT_NAME=issues ISSUE_NUM=7 ASSIGNEE=someone assign_maintainer.sh
set -euo pipefail

if [ -z "${ASSIGNEE:-}" ]; then
  echo "assign-maintainer: no assignee was given; nothing is assigned"
  exit 0  # passes: no assignee is configured, which is the off switch
fi
if [ "${EVENT_NAME:-}" = "issues" ]; then
  NUM="${ISSUE_NUM:-}"
else
  NUM="${PR_NUM:-}"
fi
[ -n "$NUM" ] || { echo "::error::assign-maintainer: the event carries no number" >&2; exit 1; }
gh api "repos/$REPO/issues/$NUM/assignees" \
  -f "assignees[]=$ASSIGNEE" --silent 2> /dev/null || true
