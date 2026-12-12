#!/usr/bin/env bash
# Checks that the prebuilt capability built an artifact it could not restore.
#
# The check of the prebuilt capability, run by the rust-prebuilt job of
# self-check.yml on a fixture whose cache holds nothing. The artifact must have
# been made by the make target, never restored: the capability's cache-hit
# result is not 'true', and the artifact holds the words the target writes.
# write_result puts that result in the run's env file as PREBUILT_CACHE_HIT. It fails with
# `::error::prebuilt: <what was wanted and what was found>`.
#
# Env: PREBUILT_CACHE_HIT  the capability's cache-hit output
#      PREBUILT_FILE       the artifact the make target writes
#      PREBUILT_CONTENT    what the artifact holds when the target built it
#
# Usage: PREBUILT_FILE=<file> PREBUILT_CONTENT=<text> check_prebuilt.sh
set -euo pipefail

die() {
  echo "::error::prebuilt: $*" >&2
  exit 1
}

file="${PREBUILT_FILE:-}"
[ -n "$file" ] || die "PREBUILT_FILE is not set"
[ -n "${PREBUILT_CONTENT:-}" ] || die "PREBUILT_CONTENT is not set"

[ "${PREBUILT_CACHE_HIT:-}" != true ] || die "the artifact was restored (cache-hit true); the check needs one that was built"
[ -f "$file" ] || die "$file does not exist"
got="$(cat "$file")"
[ "$got" = "$PREBUILT_CONTENT" ] || die "$file holds '$got', the make target writes '$PREBUILT_CONTENT'"
echo "prebuilt: $file was built, not restored"
