#!/usr/bin/env bash
# Works out the archive reference and the state file of one slot.
#
# The registry-cache capability's reference step, one place for both phases. A slot is the
# thing there is one live archive of, and it is the tag. It holds lower-case letters, digits
# and ._- and at most 100 characters, and starts with a letter or a digit. Anything else is an
# error: a slot that was changed or cut in silence could meet another slot's archive.
#
# Result, written to RESULT_FILE, which the action sets to GITHUB_OUTPUT:
#   ref=<registry>/<package>:<slot>
#   package=<the package path, in lower case>
#   state=<file in RUNNER_TEMP that carries the restore's result to the save phase>
#
# The restore's result crosses to the save phase (a separate invocation) through a file in
# RUNNER_TEMP, never GITHUB_ENV, whose dynamic writes are a code-execution surface.
#
# Usage: INPUTS_REGISTRY=<host> INPUTS_PACKAGE=<path or empty> REPO=<owner/repo>
#        INPUTS_SLOT=<slot> RUNNER_TEMP=<folder> [RESULT_FILE=<file>] resolve_cache_ref.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

# The letters are written out: a range takes upper-case letters in some locales.
case "$INPUTS_SLOT" in
  '' | [!abcdefghijklmnopqrstuvwxyz0123456789]* | *[!abcdefghijklmnopqrstuvwxyz0123456789._-]*)
    echo "::error::registry-cache: slot '$INPUTS_SLOT' must hold lower-case letters, digits and ._- only, and start with a letter or a digit" >&2
    exit 1 ;;
esac
if [ "${#INPUTS_SLOT}" -gt 100 ]; then
  echo "::error::registry-cache: slot '$INPUTS_SLOT' has ${#INPUTS_SLOT} characters, the limit is 100" >&2
  exit 1
fi
# Package paths are lower case on GHCR.
pkg="$(printf '%s' "${INPUTS_PACKAGE:-$REPO/cache}" | tr '[:upper:]' '[:lower:]')"
write_result ref "$INPUTS_REGISTRY/$pkg:$INPUTS_SLOT"
write_result package "$pkg"
write_result state "$RUNNER_TEMP/registry-cache/$INPUTS_SLOT.state"
echo "ref: $INPUTS_REGISTRY/$pkg:$INPUTS_SLOT"
