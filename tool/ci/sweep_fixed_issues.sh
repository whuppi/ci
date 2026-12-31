#!/usr/bin/env bash
# Reminds the open issues whose fix is released, then closes them after the window.
#
# The sweep job of auto-close.yml. It reads the open issues with the fixed-stage
# label, never a pull request:
#   no closing mark    idle for DAYS_BEFORE_REMINDER days: the reminder is posted
#                      and the closing mark set
#   a closing mark     idle for DAYS_AFTER_REMINDER days since: the closing notice
#                      is posted and the issue closed as completed
# Idle days count from the issue's last update, so any comment restarts the
# count, and so does the reminder itself. The mark stays on when a comment comes:
# only a line that begins `keep open` ends the lifecycle (keep_open_issue.sh). The
# label names come from tool/labels.json, by role.
#
# Env: REPO                  the repository, owner/name
#      DAYS_BEFORE_REMINDER  idle days before the reminder (whole number)
#      DAYS_AFTER_REMINDER   idle days after the reminder before the close (whole number)
#      GH_TOKEN              is read by gh
# Usage: REPO=o/r DAYS_BEFORE_REMINDER=4 DAYS_AFTER_REMINDER=3 sweep_fixed_issues.sh
set -euo pipefail

labels="${BASH_SOURCE[0]%/*}/../labels.json"
fixed=$(jq -r '.[] | select(.role == "fixed-stage") | .name' "$labels")
mark=$(jq -r '.[] | select(.role == "closing-mark") | .name' "$labels")

for days in "${DAYS_BEFORE_REMINDER:-}" "${DAYS_AFTER_REMINDER:-}"; do
  case "$days" in
    '' | *[!0-9]*) echo "sweep_fixed_issues: a window input is not a whole number: '$days'" >&2; exit 2 ;;
  esac
done

issues=$(gh api --paginate "repos/$REPO/issues?state=open&labels=$fixed&per_page=100" \
  | jq -rs --arg mark "$mark" 'add // [] | .[] | select(.pull_request | not)
      | [.number, ((now - (.updated_at | fromdateiso8601)) | floor), any(.labels[]; .name == $mark)] | @tsv')

reminded=0
closed=0
kept=0
while IFS=$'\t' read -r num idle marked; do
  [ -n "$num" ] || continue
  if [ "$marked" = true ] && [ "$idle" -ge $((DAYS_AFTER_REMINDER * 86400)) ]; then
    gh issue comment "$num" --repo "$REPO" --body "Closed: marked $fixed with no reply in the window. Reply with a line that begins \`keep open: your reason\` and it reopens."
    gh issue close "$num" --repo "$REPO" --reason completed
    closed=$((closed + 1))
  elif [ "$marked" = false ] && [ "$idle" -ge $((DAYS_BEFORE_REMINDER * 86400)) ]; then
    gh issue comment "$num" --repo "$REPO" --body "Closes after $DAYS_AFTER_REMINDER days without a reply. If it still affects you, reply with a line that begins \`keep open: your reason\` and it stays open."
    gh issue edit "$num" --repo "$REPO" --add-label "$mark"
    reminded=$((reminded + 1))
  else
    kept=$((kept + 1))
  fi
done <<< "$issues"
echo "sweep: $reminded reminded, $closed closed, $kept inside their window"
