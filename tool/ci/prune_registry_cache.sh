#!/usr/bin/env bash
# Deletes old versions of a repository's registry-cache package on GHCR.
#
# GHCR never evicts, so a package that receives a new archive on every key
# change grows forever. Versions carrying a fallback tag (`*-latest`) are the
# warm source the next run reads and stay; untagged versions (what a
# re-pointed fallback leaves behind) always go; every other version older than
# the retention window goes. Org- and user-owned packages live under different
# API routes, so the owner's type is read first.
#
# Env: OWNER     the package owner (an org login or a user login)
#      REPO_NAME the repository name; the default package is <repo>/cache
#      PACKAGE_IN the package path, empty takes the default
#      DAYS      the retention window, in days
#      GH_TOKEN  is read by gh
# Prints each deletion and the two counts.
#
# Usage: OWNER=o REPO_NAME=r PACKAGE_IN= DAYS=14 prune_registry_cache.sh
set -euo pipefail

pkg="${PACKAGE_IN:-$REPO_NAME/cache}"
pkg=$(printf '%s' "$pkg" | tr '[:upper:]' '[:lower:]')
enc=$(printf '%s' "$pkg" | sed 's#/#%2F#g')
kind=$(gh api "users/$OWNER" --jq .type)
if [ "$kind" = Organization ]; then base="orgs/$OWNER"; else base="users/$OWNER"; fi
cutoff=$(date -u -d "-${DAYS} days" +%Y-%m-%dT%H:%M:%SZ 2> /dev/null || date -u -v-"${DAYS}"d +%Y-%m-%dT%H:%M:%SZ)
echo "package $pkg — deleting versions updated before $cutoff (fallback tags kept)"
kept=0
deleted=0
while IFS=$'\t' read -r id updated tags; do
  keep=false
  case ",$tags," in *-latest,*) keep=true ;; esac
  if [ "$keep" = false ] && { [ -z "$tags" ] || [[ "$updated" < "$cutoff" ]]; }; then
    if gh api -X DELETE "$base/packages/container/$enc/versions/$id" > /dev/null; then
      deleted=$((deleted + 1))
      echo "  deleted $id (${tags:-untagged}, $updated)"
    fi
  else
    kept=$((kept + 1))
  fi
done < <(gh api --paginate "$base/packages/container/$enc/versions?per_page=100" \
  --jq '.[] | [.id, .updated_at, ((.metadata.container.tags // []) | join(","))] | @tsv' 2> /dev/null || true)
echo "prune-registry-cache: deleted $deleted, kept $kept"
