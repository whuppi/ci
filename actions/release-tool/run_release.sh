#!/usr/bin/env bash
# Runs the shared tool/ci/release.sh of this repository's own copy, in the
# caller's working directory. In the environment:
#   INPUTS_MODE  the release.sh mode (such as --gate)
#   INPUTS_TAG   the tag argument for the modes that take one; empty for none
#
# Override for the offline test (run_release_test.sh):
#   RELEASE_TOOL_ROOT  the repository root that holds tool/ci/release.sh
#                      (default: the root of the action cache copy, found
#                      from capability_lib.sh)
#
# Usage: INPUTS_MODE=<mode> [INPUTS_TAG=<tag>] run_release.sh
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"
ROOT="${RELEASE_TOOL_ROOT:-$(ci_root)}"
if [ -n "${INPUTS_TAG-}" ]; then
  bash "$ROOT/tool/ci/release.sh" "${INPUTS_MODE-}" "$INPUTS_TAG"
else
  bash "$ROOT/tool/ci/release.sh" "${INPUTS_MODE-}"
fi
