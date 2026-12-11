#!/usr/bin/env bash
# Keeps one pull request per kind of automatic upgrade: its branch, then its commit.
#
# An upgrade job changes files and wants them in a pull request that is opened
# once and then updated, never opened twice. The kind is known by its label,
# so two kinds never share one. Two phases, with the job's own change between:
#
#   prepare  sets the commit identity of the Actions bot, makes the label when
#            the repository lacks it, finds the open pull request that carries
#            it, and checks the branch out: the remote branch when there is
#            such a pull request (its commits are kept), a new one otherwise.
#            Writes existing-pr=<number or empty> to RESULT_FILE.
#   open     adds the paths, commits, and pushes. With nothing to commit it
#            says so and ends well: nothing was upgraded. With no pull request
#            yet it pushes with force (a branch left by a closed pull request
#            is debris, and only this job pushes it; a lease fails when there
#            is no remote-tracking ref) and opens a draft; with one it pushes
#            on top and rewrites the title and the body.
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
branch="${INPUTS_BRANCH:-}"
label="${INPUTS_LABEL:-}"
[ -n "$branch" ] || die "INPUTS_BRANCH is not set"
[ -n "$label" ] || die "INPUTS_LABEL is not set"

prepare() {
  local existing
  git config user.name "github-actions[bot]"
  git config user.email "github-actions[bot]@users.noreply.github.com"
  gh auth setup-git
  gh label create "$label" --description "${INPUTS_LABEL_TEXT:-An automatic upgrade}" --color 1d76db 2> /dev/null || true
  existing="$(gh pr list --label "$label" --state open --json number --jq '.[0].number // empty')" || die "the open pull requests could not be listed"
  if [ -n "$existing" ]; then
    echo "upgrade-pr: pull request $existing is open; its branch $branch is kept"
    git fetch origin "$branch" 2> /dev/null || true
    git checkout -B "$branch" "origin/$branch" 2> /dev/null || git checkout -b "$branch"
  else
    echo "upgrade-pr: no open pull request carries $label; $branch starts new"
    git checkout -b "$branch"
  fi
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
    return 0
  fi
  git commit -m "$title"
  if [ -n "$existing" ]; then
    git push origin "$branch"
    gh pr edit "$existing" --title "$title" --body-file "$body"
  else
    git push --force origin "$branch"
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
