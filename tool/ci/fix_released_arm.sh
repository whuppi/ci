#!/usr/bin/env bash
# Holds the fix-released label to its verdict, then posts the opt-out notice.
#
# Runs when the label is added. The label stays only when a comment on the
# issue names the version of a stable release: a release the repository lists
# that is neither a prerelease nor a draft. Only a comment by a maintainer
# (author association OWNER, MEMBER or COLLABORATOR) or by a bot (user type
# Bot) counts; a reporter's comment never does. Otherwise the label comes off
# with one comment saying what it needs. A version counts when it stands alone in
# the text: 6.0.9 does not match 6.0.90, 6.0.9-beta or 16.0.9, and a version
# written with a leading v (v6.0.9) matches. A prerelease never gets the label:
# its comment is posted from outside this repository, so the rule lives here
# in the documentation only.
#
# The notice states the window the workflow passes in, and a reply that begins
# with `keep open` ends it (keep_open_issue.sh). The window is the sum of the
# two inputs, so the notice cannot drift from the sweep.
#
# Env: REPO                  the repository, owner/name
#      NUM                   the issue number
#      DAYS_BEFORE_REMINDER  idle days before the reminder (whole number)
#      DAYS_AFTER_REMINDER   days after the reminder before the close (whole number)
#      GH_TOKEN              is read by gh
# Usage: REPO=o/r NUM=5 DAYS_BEFORE_REMINDER=4 DAYS_AFTER_REMINDER=3 fix_released_arm.sh
set -euo pipefail

fixed=$(jq -r '.[] | select(.role == "fixed-stage") | .name' "${BASH_SOURCE[0]%/*}/../labels.json")

for days in "${DAYS_BEFORE_REMINDER:-}" "${DAYS_AFTER_REMINDER:-}"; do
  case "$days" in
    '' | *[!0-9]*) echo "fix_released_arm: a window input is not a whole number: '$days'" >&2; exit 2 ;;
  esac
done
window=$((DAYS_BEFORE_REMINDER + DAYS_AFTER_REMINDER))

stable=$(gh api "repos/$REPO/releases" --paginate \
  | jq -rs 'add // [] | .[] | select(.prerelease == false and .draft == false) | .tag_name')
text=$(gh api "repos/$REPO/issues/$NUM/comments" --paginate \
  | jq -rs 'add // [] | .[]
      | select(.author_association == "OWNER" or .author_association == "MEMBER"
        or .author_association == "COLLABORATOR" or .user.type == "Bot")
      | .body // ""')

named=''
while IFS= read -r tag; do
  [ -n "$tag" ] || continue
  version=${tag#v}
  escaped=$(printf '%s' "$version" | sed 's/[.+*?()|^$\[]/\\&/g')
  if grep -Eq "(^|[^-+0-9.[:alnum:]]|(^|[^[:alnum:]])v)${escaped}($|[^-+.0-9[:alnum:]]|[.]($|[^0-9[:alnum:]]))" <<< "$text"; then
    named=$version
    break
  fi
done <<< "$stable"

if [ -z "$named" ]; then
  gh issue edit "$NUM" --repo "$REPO" --remove-label "$fixed"
  gh issue comment "$NUM" --repo "$REPO" --body 'Taken off fix-released: say which stable release carries the fix, by its version (a prerelease does not count), then set the label again.'
  exit 0  # passes: the label is taken off and the author is asked for the release
fi

gh issue comment "$NUM" --repo "$REPO" --body "Marked fix-released: closes after $window days without a reply. Still need it open? Reply with a line that begins \`keep open: your reason\` (example: keep open: still crashes on Android 14). If the fix works, you can close it yourself. A maintainer's keep open does not count: a maintainer clears \`kept-open\` by hand."
