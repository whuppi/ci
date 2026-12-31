#!/usr/bin/env bash
# Deletes old versions of a repository's registry-cache package on GHCR.
#
# GHCR never evicts. Two kinds of version go, whatever their tags are named:
#   - one with no tag, 2 days after its last update: a save moved the slot's tag
#     away from it, and a run that was reading it has long ended
#   - every version 30 days after its last update: a slot in use is saved again
#     each week, so an older one is a slot that nothing writes any more
# A list that cannot be read and a delete that fails turn the run red: a package
# that is not pruned grows without a sign. GitHub refuses to delete a version with
# more than 5,000 downloads; its support can.
#
# Org- and user-owned packages live under different API routes, so the owner's
# type is read first.
#
# Env: OWNER      the package owner (an org login or a user login)
#      REPO_NAME  the repository name; the default package is <repo>/cache
#      PACKAGE_IN the package path, empty takes the default
#      GH_TOKEN   is read by gh
# Prints each deletion and the counts.
#
# Usage: OWNER=o REPO_NAME=r PACKAGE_IN= prune_registry_cache.sh
set -euo pipefail

untagged_seconds=$((2 * 86400))
tagged_seconds=$((30 * 86400))

pkg="${PACKAGE_IN:-$REPO_NAME/cache}"
pkg=$(printf '%s' "$pkg" | tr '[:upper:]' '[:lower:]')
enc=$(printf '%s' "$pkg" | sed 's#/#%2F#g')
kind=$(gh api "users/$OWNER" --jq .type)
if [ "$kind" = Organization ]; then base="orgs/$OWNER"; else base="users/$OWNER"; fi
echo "package $pkg: versions with no tag go after 2 days, every version after 30"

listing_error=$(mktemp)
versions=$(gh api --paginate "$base/packages/container/$enc/versions?per_page=100" \
  --jq '.[] | [.id, ((now - (.updated_at | fromdateiso8601)) | floor), ((.metadata.container.tags // []) | join(","))] | @tsv' 2> "$listing_error") || {
  if grep -q 'HTTP 404' "$listing_error"; then
    echo "prune-registry-cache: $pkg does not exist yet, nothing to prune"
    exit 0  # passes: no package means nothing was ever saved
  fi
  cat "$listing_error" >&2
  echo "::error::prune-registry-cache: the versions of $pkg could not be listed" >&2
  exit 1
}
kept=0
deleted=0
failed=0
while IFS=$'\t' read -r id age tags; do
  [ -n "$id" ] || continue
  limit=$tagged_seconds
  [ -n "$tags" ] || limit=$untagged_seconds
  if [ "$age" -lt "$limit" ]; then
    kept=$((kept + 1))
  elif gh api -X DELETE "$base/packages/container/$enc/versions/$id" > /dev/null; then
    deleted=$((deleted + 1))
    echo "  deleted $id (${tags:-untagged}, $((age / 86400)) days old)"
  else
    failed=$((failed + 1))
    echo "::error::prune-registry-cache: version $id (${tags:-untagged}, $((age / 86400)) days old) could not be deleted" >&2
  fi
done <<< "$versions"
echo "prune-registry-cache: deleted $deleted, kept $kept, failed $failed"
[ "$failed" = 0 ]
