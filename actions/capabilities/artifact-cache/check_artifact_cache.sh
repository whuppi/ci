#!/usr/bin/env bash
# Checks that the artifact-cache capability built an artifact it could not restore.
#
# The check of the artifact-cache capability, run by the rust-artifact-cache job of
# self-check.yml on a fixture whose cache holds nothing. The artifact must have
# been made by the make target, never restored: the capability's cache-hit
# result is not 'true', and the artifact holds the words the target writes.
# write_result puts that result in the run's env file as ARTIFACT_CACHE_CACHE_HIT. It fails with
# `::error::artifact-cache: <what was wanted and what was found>`.
#
# Env: ARTIFACT_CACHE_CACHE_HIT  the capability's cache-hit output
#      ARTIFACT_CACHE_FILE       the artifact the make target writes
#      ARTIFACT_CACHE_CONTENT    what the artifact holds when the target built it
#
# Usage: ARTIFACT_CACHE_FILE=<file> ARTIFACT_CACHE_CONTENT=<text> check_artifact_cache.sh
set -euo pipefail

die() {
  echo "::error::artifact-cache: $*" >&2
  exit 1
}

file="${ARTIFACT_CACHE_FILE:-}"
[ -n "$file" ] || die "ARTIFACT_CACHE_FILE is not set"
[ -n "${ARTIFACT_CACHE_CONTENT:-}" ] || die "ARTIFACT_CACHE_CONTENT is not set"

[ "${ARTIFACT_CACHE_CACHE_HIT:-}" != true ] || die "the artifact was restored (cache-hit true); the check needs one that was built"
[ -f "$file" ] || die "$file does not exist"
got="$(cat "$file")"
[ "$got" = "$ARTIFACT_CACHE_CONTENT" ] || die "$file holds '$got', the make target writes '$ARTIFACT_CACHE_CONTENT'"
echo "artifact-cache: $file was built, not restored"
