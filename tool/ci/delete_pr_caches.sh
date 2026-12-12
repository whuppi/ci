#!/usr/bin/env bash
# Deletes every Actions cache a closed pull request's merge ref wrote.
#
# GitHub scopes a cache to the ref that wrote it; the day a pull request
# closes, everything it saved under refs/pull/N/merge is readable by nothing
# and still counts against the repository's quota. Deleting on close is the
# pattern GitHub documents. The id pins one entry: keys repeat across refs,
# so only the id is safe to delete by.
#
# Env: REPO  the repository, owner/name
#      REF   the ref whose caches go, such as refs/pull/12/merge
#      GH_TOKEN is read by gh
# A delete that fails (the entry was already evicted) is passed over; the
# count of the entries deleted is printed.
#
# Usage: REPO=whuppi/demo REF=refs/pull/12/merge delete_pr_caches.sh
set -euo pipefail

[ -n "${REPO:-}" ] && [ -n "${REF:-}" ] || {
  echo "::error::delete-pr-caches: REPO and REF must be set" >&2
  exit 1
}

# IDs via the REST API rather than `gh cache delete <key>`: keys
# are not unique across refs (the same key exists on dev and on
# every PR that wrote it), and only the id pins one entry.
ids=$(gh api --paginate \
  "repos/$REPO/actions/caches?ref=$REF&per_page=100" \
  --jq '.actions_caches[].id')
n=0
for id in $ids; do
  # One failed delete (already evicted) must not abort the loop.
  if gh api -X DELETE "repos/$REPO/actions/caches/$id" > /dev/null; then
    n=$((n + 1))
  fi
done
echo "deleted $n cache entries on $REF"
