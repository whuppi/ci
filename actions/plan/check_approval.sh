#!/usr/bin/env bash
# The approval the strangers' road stands on, checked in the run that takes it:
# the base branch's .github/reviews.yml states a list of reviewers for the
# environment, and GitHub holds it as the file states it
# (tool/ci/check_environments.sh). An environment with no reviewer starts its
# jobs at once, for anyone's pull request.
#
# Env: REPOSITORY  owner/name;  GH_TOKEN  for gh;  BASE_SHA  the base commit;
#      CHECK_ENVIRONMENTS  the comparison, for the offline test (default the
#      repository's own tool/ci/check_environments.sh).
# Usage: check_approval.sh <environment>
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
environment="${1:?usage: check_approval.sh <environment>}"
compare="${CHECK_ENVIRONMENTS:-$here/../../tool/ci/check_environments.sh}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/.github"
gh api -H 'Accept: application/vnd.github.raw' "repos/$REPOSITORY/contents/.github/reviews.yml?ref=$BASE_SHA" > "$work/.github/reviews.yml"
reviews="$(yq -o=json '.' "$work/.github/reviews.yml")"
if ! jq -e --arg name "$environment" '.environments[$name].reviewers | type == "array" and length > 0' <<< "$reviews" > /dev/null; then
  echo "::error::plan: .github/reviews.yml names no reviewers for the environment $environment, whose approval is all that stands before a stranger's rows" >&2
  exit 1
fi
bash "$compare" --only "$environment" "$work"
