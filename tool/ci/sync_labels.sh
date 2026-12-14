#!/usr/bin/env bash
# Makes a repository's labels equal to its label manifests, authoritatively.
#
# The labels every repository carries are tool/labels.json, stamped from
# whuppi/ci; a repository's own few (a label of its domain) are
# .github/labels.extra.json. A name in both is the repository's. Missing
# labels are created, changed ones recoloured and redescribed, and any label
# the manifests do not list is deleted. A failed API call aborts the run: a
# sync that half-applies must be loud.
#
# Env: REPO  the repository, owner/name; GH_TOKEN is read by gh
# Overrides for the offline test (sync_labels_test.sh); their defaults are
# what a runner uses:
#   SYNC_LABELS_SHARED  the shared labels file   (default tool/labels.json)
#   SYNC_LABELS_EXTRA   the repository's own file
#                       (default .github/labels.extra.json, absent is empty)
#
# Usage: REPO=whuppi/demo GH_TOKEN=... sync_labels.sh
set -euo pipefail

[ -n "${REPO:-}" ] || { echo "::error::sync-labels: REPO is not set" >&2; exit 1; }
shared="${SYNC_LABELS_SHARED:-tool/labels.json}"
extra="${SYNC_LABELS_EXTRA:-.github/labels.extra.json}"
[ -f "$extra" ] || extra=/dev/null

manifest=$(mktemp)
trap 'rm -f "$manifest"' EXIT
jq -s '(.[0] // []) as $shared | (.[1] // []) as $own | ($shared | map(select(.name as $n | ($own | map(.name) | index($n)) | not))) + $own' "$shared" "$extra" > "$manifest"

# GitHub refuses a label description over 100 characters (HTTP 422) after the
# labels before it were already written, so a long one stops the sync here,
# before any call, naming the label.
long="$(jq -r '.[] | select((.description // "") | length > 100) | .name' "$manifest")"
[ -z "$long" ] || { echo "::error::sync-labels: a description over GitHub's 100 characters: $(echo $long)" >&2; exit 1; }

# Names GitHub currently has (paginated; our set fits one page).
existing="$(gh api --paginate "repos/$REPO/labels" --jq '.[].name')"

# Upsert every label the manifest declares.
n="$(jq 'length' "$manifest")"
i=0
while [ "$i" -lt "$n" ]; do
  name="$(jq -r ".[$i].name" "$manifest")"
  color="$(jq -r ".[$i].color" "$manifest")"
  desc="$(jq -r ".[$i].description" "$manifest")"
  if printf '%s\n' "$existing" | grep -xF "$name" > /dev/null; then
    gh api -X PATCH "repos/$REPO/labels/$name" \
      -f color="$color" -f description="$desc" --silent
    echo "updated  $name"
  else
    gh api -X POST "repos/$REPO/labels" \
      -f name="$name" -f color="$color" -f description="$desc" --silent
    echo "created  $name"
  fi
  i=$((i + 1))
done

# Authoritative: delete any label the manifest does not list.
wanted="$(jq -r '.[].name' "$manifest")"
while IFS= read -r name; do
  [ -n "$name" ] || continue
  if ! printf '%s\n' "$wanted" | grep -xF "$name" > /dev/null; then
    gh api -X DELETE "repos/$REPO/labels/$name" --silent
    echo "deleted  $name"
  fi
done < <(printf '%s\n' "$existing")
