#!/usr/bin/env bash
# Labels a pull request from its title and its branch pair, from the facts of
# tool/labels.json: the label whose fact is a fix title holds the fix type, the
# one whose fact is a feat title the feat type, and the one whose fact is a
# branch pair follows the pair. A title type holds one label: a fix title has
# its fix label and not its feat label, a feat title the reverse, and a title of
# neither has neither. The pair label is on when the pair is dev → prod and off
# otherwise. A label call that fails, or a label that cannot be taken off,
# prints a warning naming the label; triage never blocks a pull request, so the
# job still passes.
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

here="$(cd "$(dirname "$0")" && pwd)"
table="$here/../labels.json"
fix_label="$(jq -r '.[] | select(.fact.title == "fix") | .name' "$table")"
feat_label="$(jq -r '.[] | select(.fact.title == "feat") | .name' "$table")"
pair_label="$(jq -r '.[] | select(.fact.pair != null) | .name' "$table")"
pair="$(jq -r '.[] | select(.fact.pair != null) | "\(.fact.pair.head) \(.fact.pair.base)"' "$table")"

add_label() {  # name
  gh api "repos/$REPO/issues/$PR/labels" -f "labels[]=$1" --silent 2> /dev/null \
    || echo "::warning::triage: label $1 could not be added to pull request $PR; run the label sync" >&2
}

remove_label() {  # name: taken off only when the pull request carries it
  local current
  current="$(gh api "repos/$REPO/issues/$PR/labels" --jq '.[].name' 2> /dev/null)" \
    || { echo "::warning::triage: the labels of pull request $PR could not be read, so $1 was not checked" >&2; return 0; }  # passes: triage never blocks a pull request, and the warning names the label
  if grep -xF -- "$1" <<< "$current" > /dev/null; then
    gh api -X DELETE "repos/$REPO/issues/$PR/labels/$1" --silent 2> /dev/null \
      || echo "::warning::triage: label $1 could not be taken off pull request $PR" >&2
  fi
}

if grep -E '^fix(\(|!?:)' <<< "$TITLE" > /dev/null; then
  add_label "$fix_label"
  remove_label "$feat_label"
elif grep -E '^feat(\(|!?:)' <<< "$TITLE" > /dev/null; then
  add_label "$feat_label"
  remove_label "$fix_label"
else
  remove_label "$fix_label"
  remove_label "$feat_label"
fi
if [ "$HEAD $BASE" = "$pair" ]; then
  add_label "$pair_label"
else
  remove_label "$pair_label"
fi
