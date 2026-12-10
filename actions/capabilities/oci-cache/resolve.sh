#!/usr/bin/env bash
# Works out the archive reference, the fallback reference and the state file
# of one cache family.
#
# The oci-cache capability's reference step: ref and tag rules in one place, so
# the restore and the save phase never drift. Both phases read the three lines
# this script writes to RESOLVE_RESULT, which the action copies to GITHUB_OUTPUT:
#   ref=<registry>/<package>:<tag of the exact key>
#   fallback_ref=<registry>/<package>:<tag of the fallback>   (empty without one)
#   state=<file in RUNNER_TEMP that carries the restore result to the save phase>
#
# The restore result crosses to the save phase (a separate invocation) through
# a file in RUNNER_TEMP, never GITHUB_ENV, whose dynamic writes are a
# code-execution surface.
#
# Usage: REGISTRY=<host> PACKAGE=<path or empty> REPO=<owner/repo>
#        NAME=<family> KEY=<key> FALLBACK=<tag or empty>
#        RUNNER_TEMP=<folder> [RESOLVE_RESULT=<file>] resolve.sh
set -euo pipefail

# Package paths are lowercase on GHCR.
pkg="${PACKAGE:-$REPO/cache}"; pkg=$(printf '%s' "$pkg" | tr '[:upper:]' '[:lower:]')
# An OCI tag is [A-Za-z0-9_][A-Za-z0-9_.-]{0,127}; keys carry the
# family name so two families can never collide on one tag.
tag_of() { printf '%s' "$1" | tr -c 'A-Za-z0-9_.\n-' '-' | cut -c1-128 | sed -E 's/^[.-]/_/'; }
for v in NAME KEY FALLBACK; do
  if printf '%s' "${!v}" | grep '[^A-Za-z0-9_.-]' >/dev/null; then echo "::warning::oci-cache: $v contains characters outside [A-Za-z0-9_.-]; they become '-'"; fi
done
# FORMAT is part of every tag. Bump it whenever the way archives are
# PRODUCED changes (tar flags, symlink handling, compression): an
# exact-key hit never re-saves, so without the bump every existing
# tag keeps serving an archive the new restore rules can't use.
FORMAT=2
key_tag=$(tag_of "v$FORMAT-$NAME-$KEY")
fb_tag=""; [ -n "$FALLBACK" ] && fb_tag=$(tag_of "v$FORMAT-$NAME-$FALLBACK")
{
  echo "ref=$REGISTRY/$pkg:$key_tag"
  echo "fallback_ref=${fb_tag:+$REGISTRY/$pkg:$fb_tag}"
  echo "state=$RUNNER_TEMP/oci-cache/$(printf '%s' "$NAME" | tr -c 'A-Za-z0-9\n' '_').hit"
} > "${RESOLVE_RESULT:-/dev/null}"
echo "ref: $REGISTRY/$pkg:$key_tag"
