#!/usr/bin/env bash
# Fails when the GitHub Actions cache holds an entry of the run's own ref.
#
# No repository of whuppi uses the Actions cache. The workflow lint refuses the
# actions it knows; this finds what the lint cannot see: a new version of a listed
# action that caches by default, or an action that caches inside itself. It reads
# the run's own ref alone, so what another branch left cannot turn it red.
#
# A list that cannot be read is a failure too: a check never passes by skipping.
#
# Usage: REPO=<owner/repo> REF=<the run's ref> GH_TOKEN=<token> no_actions_cache.sh
set -euo pipefail

if ! keys="$(gh api --paginate "repos/$REPO/actions/caches?ref=$REF&per_page=100" --jq '.actions_caches[].key')"; then
  echo "::error::gate: the Actions caches of $REF could not be listed; the gate's job needs actions: read" >&2
  exit 1
fi
if [ -n "$keys" ]; then
  echo "::error::gate: the Actions cache holds entries of $REF, and nothing here may write there. Find the step that saved them, then delete them:" >&2
  printf '%s\n' "$keys" | sed 's/^/  /' >&2
  exit 1
fi
echo "gate: the Actions cache holds nothing of $REF"
