#!/usr/bin/env bash
# Honors a `keep open` opt-out on a resolved issue.
#
# A reply carrying the words keep open pulls the `resolved` label (and the
# closing-soon marker, if it came) off the issue and posts a comment naming
# who kept it open and why. The reflected reason is defanged before the bot
# echoes it back: URLs and markdown links (phishing relay) and @/<> (ping
# amplification) leave the text, so attacker-chosen words cannot weaponize
# the bot's own comment. The maintainer mention and the replier's login are
# trusted and stay. An empty MAINTAINERS mentions nobody: the comment opens
# with the act, not a ping.
#
# Env: REPO        the repository, owner/name
#      NUM         the issue number
#      BODY        the comment body (untrusted: cut and defanged, never run)
#      WHO         the replier's login
#      MAINTAINERS the text to mention, empty mentions nobody
#      GH_TOKEN    is read by gh
# Exits 0 without acting when the body does not carry the words.
#
# Usage: REPO=o/r NUM=5 BODY='keep open: still crashes' WHO=usr MAINTAINERS='@o/team' keep_open_issue.sh
set -euo pipefail

grep -iE 'keep open' <<< "${BODY:-}" > /dev/null || exit 0

reason=$(printf '%s' "$BODY" | tr '\n' ' ' \
  | sed -E 's/.*[Kk]eep [Oo]pen//' \
  | sed -E 's/^[[:space:]:,.-]+//' \
  | sed -E 's#https?://[^[:space:]]*##g; s#www\.[^[:space:]]*##g' \
  | sed -E 's/\]\([^)]*\)//g' \
  | tr -d '@<>`' \
  | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' \
  | cut -c1-280)
[ -n "$reason" ] || reason='(no reason given, see the comment)'

gh issue edit "$NUM" --repo "$REPO" --remove-label resolved
# may also carry the stale marker if it opted out during the close window
gh issue edit "$NUM" --repo "$REPO" --remove-label bot-closing-soon 2> /dev/null || true
if [ -n "${MAINTAINERS:-}" ]; then
  body=$(printf '%s kept open by @%s.\nReason: %s' "$MAINTAINERS" "$WHO" "$reason")
else
  body=$(printf 'Kept open by @%s.\nReason: %s' "$WHO" "$reason")
fi
gh issue comment "$NUM" --repo "$REPO" --body "$body"
