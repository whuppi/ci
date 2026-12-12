#!/usr/bin/env bash
# Decides whether a pull request asks for a legal promotion path.
#
# The chain is branch → branch with a fixed direction: prod takes work only
# from dev or a hotfix branch, and dev never takes anything back from prod.
# Every other pair is ordinary work inside one lane and passes.
#
# Env: BASE  the pull request's base branch
#      HEAD  the pull request's head branch
# Prints the decision; an illegal path fails with 1 and an ::error line.
#
# Usage: BASE=prod HEAD=dev check_promotion.sh
set -euo pipefail

base="${BASE:-}"
head="${HEAD:-}"
echo "PR: $head → $base"
if [ "$base" = "prod" ] && [ "$head" != "dev" ] && [ "${head#hotfix/}" = "$head" ]; then
  echo "::error::prod only accepts PRs from dev or hotfix/* branches. Got: $head → prod"
  exit 1
fi
if [ "$base" = "dev" ] && [ "$head" = "prod" ]; then
  echo "::error::dev does not accept PRs from prod. Got: prod → dev"
  exit 1
fi
echo "✓ Valid promotion path: $head → $base"
