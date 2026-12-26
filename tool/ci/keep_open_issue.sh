#!/usr/bin/env bash
# Honors a `keep open` opt-out on a fix-released issue.
#
# A reply counts only when one of its lines begins with keep open (any case,
# after optional spaces); the words anywhere else change nothing. The opt-out
# reopens the issue when the sweep had closed it, pulls the fix-released label
# and the closing-soon marker, sets kept-open (a stage a maintainer clears by
# hand, so no objection is lost), and posts a comment naming who kept it open
# and why. The reflected reason is defanged before the bot echoes it back: URLs
# and markdown links (phishing relay) and @/<> (ping amplification) leave the
# text, so attacker-chosen words cannot weaponize the bot's own comment. The
# maintainer mention and the replier's login are trusted and stay. An empty
# MAINTAINERS mentions nobody: the comment opens with the act, not a ping.
# The workflow's if: drops maintainers' comments before this script runs, by
# design: a maintainer's keep open is ignored and a maintainer clears kept-open.
#
# Env: REPO        the repository, owner/name
#      NUM         the issue number
#      STATE       the issue's state, open or closed
#      BODY        the comment body (untrusted: cut and defanged, never run)
#      WHO         the replier's login
#      MAINTAINERS the text to mention, empty mentions nobody
#      GH_TOKEN    is read by gh
# Exits 0 without acting when no line of the body begins with the words.
#
# Usage: REPO=o/r NUM=5 STATE=open BODY='keep open: still crashes' WHO=usr MAINTAINERS='@o/team' keep_open_issue.sh
set -euo pipefail

# The three labels come from the table by their roles, so each is written once.
labels="${BASH_SOURCE[0]%/*}/../labels.json"
fixed=$(jq -r '.[] | select(.role == "fixed-stage") | .name' "$labels")
kept=$(jq -r '.[] | select(.role == "kept-stage") | .name' "$labels")
stale=$(jq -r '.[] | select(.role == "closing-mark") | .name' "$labels")

first=$(grep -inE -m1 '^[[:space:]]*keep open' <<< "${BODY:-}" | cut -d: -f1 || true)
[ -n "$first" ] || exit 0  # passes: the comment asks for nothing

reason=$(tail -n +"$first" <<< "$BODY" \
  | sed -E '1s/^[[:space:]]*[Kk][Ee][Ee][Pp] [Oo][Pp][Ee][Nn]//' \
  | tr -d '\r' | tr '\n' ' ' \
  | sed -E 's/^[[:space:]:,.-]+//' \
  | sed -E 's#https?://[^[:space:]]*##g; s#www\.[^[:space:]]*##g' \
  | sed -E 's/\]\([^)]*\)//g' \
  | tr -d '@<>`' \
  | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' \
  | cut -c1-280)
[ -n "$reason" ] || reason='(no reason given, see the comment)'

if [ "${STATE:-open}" = closed ]; then
  gh issue reopen "$NUM" --repo "$REPO"
fi
gh issue edit "$NUM" --repo "$REPO" --remove-label "$fixed"
gh issue edit "$NUM" --repo "$REPO" --add-label "$kept"
# may also carry the stale marker if it opted out during the close window
gh issue edit "$NUM" --repo "$REPO" --remove-label "$stale" 2> /dev/null || true
if [ -n "${MAINTAINERS:-}" ]; then
  body=$(printf '%s kept open by @%s.\nReason: %s' "$MAINTAINERS" "$WHO" "$reason")
else
  body=$(printf 'Kept open by @%s.\nReason: %s' "$WHO" "$reason")
fi
gh issue comment "$NUM" --repo "$REPO" --body "$body"
