#!/usr/bin/env bash
# Keeps one pull request per kind of automatic upgrade: its branch, then its commit.
#
# An upgrade job changes files and wants them in a pull request that is opened
# once and then updated, never opened twice. The kind is known by its label,
# so two kinds never share one. Two phases, with the job's own change between:
#
#   prepare  sets the commit identity of the Actions bot, makes the label when
#            the repository lacks it, finds the open pull request that carries
#            it, and starts the branch anew from the checkout (the base): the
#            job's change is made against today's base every day, so the pull
#            request never falls behind it. A branch kept from an older day
#            already held its bump, saw "nothing changed" and stayed on its old
#            base while the base moved on and the two came to conflict.
#            Writes existing-pr=<number or empty> to RESULT_FILE.
#   open     adds the paths, commits, and pushes the branch with force (only
#            this job pushes it). With no pull request yet it opens a draft;
#            with one it rewrites the title and the body. With nothing to
#            commit it ends well, and closes an open pull request of its kind:
#            the base already has what it brought.
#
# Env, both phases: INPUTS_BRANCH (the branch, such as chore/pins),
#                   INPUTS_LABEL (the label of this kind)
#      prepare:     INPUTS_LABEL_TEXT (the label's description)
#      open:        INPUTS_EXISTING (the number prepare found, or empty),
#                   INPUTS_BASE (the branch the pull request targets),
#                   INPUTS_TITLE (the title, and the commit's message),
#                   INPUTS_PATHS (pathspecs to add, one to a line; default
#                   -u, every tracked file that changed),
#                   INPUTS_BODY_FILE (the file that holds the body)
# GH_TOKEN is read by gh.
#
# Usage: upgrade_pr.sh <prepare|open>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

die() {
  echo "::error::upgrade-pr: $*" >&2
  exit 1
}

phase="${1:-}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
branch="${INPUTS_BRANCH:-}"
label="${INPUTS_LABEL:-}"
[ -n "$branch" ] || die "INPUTS_BRANCH is not set"
# A caller in this repository names the label by its role in tool/labels.json,
# so the name is written once; a caller elsewhere names the label itself.
if [ -n "${INPUTS_LABEL_ROLE:-}" ]; then
  label="$(jq -r --arg r "$INPUTS_LABEL_ROLE" '.[] | select(.role == $r) | .name' "$here/../../tool/labels.json")"
  [ -n "$label" ] || die "no label of tool/labels.json has the role $INPUTS_LABEL_ROLE"
fi
[ -n "$label" ] || die "INPUTS_LABEL or INPUTS_LABEL_ROLE is not set"

prepare() {
  local existing
  git config user.name "github-actions[bot]"
  git config user.email "github-actions[bot]@users.noreply.github.com"
  gh auth setup-git
  # The label is the table's: the label sync makes it, and a missing one stops
  # here, since a pull request opened with an unknown label would be grey.
  gh label list --limit 500 --json name --jq '.[].name' 2> /dev/null | grep -xF -- "$label" > /dev/null \
    || die "label $label is not in the repository: run the label sync"
  existing="$(gh pr list --label "$label" --state open --json number --jq '.[0].number // empty')" || die "the open pull requests could not be listed"
  if [ -n "$existing" ]; then
    echo "upgrade-pr: pull request $existing is open; $branch starts again from the base"
  else
    echo "upgrade-pr: no open pull request carries $label; $branch starts new"
  fi
  git checkout -B "$branch"
  write_result existing-pr "$existing"
}

open() {
  local existing="${INPUTS_EXISTING:-}" base="${INPUTS_BASE:-}" title="${INPUTS_TITLE:-}" body="${INPUTS_BODY_FILE:-}" path
  local paths=()
  [ -n "$title" ] || die "INPUTS_TITLE is not set"
  [ -n "$body" ] && [ -f "$body" ] || die "INPUTS_BODY_FILE names no file: '$body'"
  [ -n "$existing" ] || [ -n "$base" ] || die "INPUTS_BASE is not set, and there is no pull request yet"
  while IFS= read -r path; do
    [ -n "$path" ] && paths+=("$path")
  done <<< "${INPUTS_PATHS:-}"
  [ "${#paths[@]}" -gt 0 ] || paths=(-u)
  git add "${paths[@]}"
  if git diff --cached --quiet; then
    echo "upgrade-pr: nothing changed; there is nothing to upgrade"
    if [ -n "$existing" ]; then
      gh pr close "$existing" --delete-branch --comment "The base already has every version this pull request brought, so it is closed."
    fi
    return 0  # passes: there is nothing to upgrade, and the stale pull request is closed
  fi
  git commit -m "$title"
  # Force: the branch is made anew from the base each day, and only this job
  # pushes it (a lease fails when there is no remote-tracking ref).
  git push --force origin "$branch"
  if [ -n "$existing" ]; then
    gh pr edit "$existing" --title "$title" --body-file "$body"
  else
    gh pr create --base "$base" --head "$branch" --title "$title" --label "$label" --draft --body-file "$body"
  fi
}

case "$phase" in
  prepare) prepare ;;
  open) open ;;
  *)
    echo "usage: $0 <prepare|open>" >&2
    exit 2
    ;;
esac
