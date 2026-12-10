#!/usr/bin/env bash
# Runs the shared tool/ci/release.sh of this repository's own copy, in the
# caller's working directory. In the environment:
#   INPUTS_MODE  the release.sh mode (such as --gate)
#   INPUTS_TAG   the tag argument for the modes that take one; empty for none
# Override, for the test:
#   CI_ROOT  the repository root that holds tool/ci/release.sh
#            (default: two folders above this script's own, which is the
#            root of the action cache copy)
set -eo pipefail

CI_ROOT="${CI_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
if [ -n "${INPUTS_TAG-}" ]; then
  bash "$CI_ROOT/tool/ci/release.sh" "${INPUTS_MODE-}" "$INPUTS_TAG"
else
  bash "$CI_ROOT/tool/ci/release.sh" "${INPUTS_MODE-}"
fi
