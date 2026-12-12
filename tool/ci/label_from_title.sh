#!/usr/bin/env bash
# Labels a pull request from its title and its branch pair.
#
# A fix title gets `bug`, a feat title gets `feature`, and a dev → prod pair
# gets `release`. A label call that fails (the label is not in the repository)
# is passed over with no noise: triage must never block a pull request.
#
# Env: REPO  the repository, owner/name
#      PR    the pull request number
#      TITLE the pull request title (untrusted: compared, never run)
#      HEAD  the head branch
#      BASE  the base branch
#      GH_TOKEN is read by gh
#
# Usage: REPO=o/r PR=7 TITLE='fix: a thing' HEAD=x BASE=y label_from_title.sh
set -euo pipefail

add_label() {  # name
  gh api "repos/$REPO/issues/$PR/labels" -f "labels[]=$1" --silent 2> /dev/null || true
}

if grep -E '^fix(\(|!?:)' <<< "$TITLE" > /dev/null; then
  add_label "bug"
elif grep -E '^feat(\(|!?:)' <<< "$TITLE" > /dev/null; then
  add_label "feature"
fi
if [ "$HEAD" = "dev" ] && [ "$BASE" = "prod" ]; then
  add_label "release"
fi
