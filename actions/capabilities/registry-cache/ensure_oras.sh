#!/usr/bin/env bash
# Installs the pinned oras, and says when it could not without failing the row.
#
# The registry-cache capability's install step. install_oras.sh does the work and exits 1 on any
# failure. A cache is an optimisation: with no oras there is no restore and no save, a warning
# says so, and the row goes on.
#
# Result: installed (install_oras.sh writes it) and available=<true|false>, in RESULT_FILE.
#
# Override for an offline test: REGISTRY_CACHE_INSTALL, the script that installs (default
# install_oras.sh beside this file).
#
# Usage: RUNNER_TEMP=<folder> [RESULT_FILE=<file>] ensure_oras.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

log="$RUNNER_TEMP/oras-install.log"
if bash "${REGISTRY_CACHE_INSTALL:-$here/install_oras.sh}" > "$log" 2>&1; then
  cat "$log"
  write_result available true
else
  # Its error lines are printed as text: an error annotation belongs to a red step.
  sed 's/^::error::/  /' "$log"
  echo "::warning::registry-cache: oras could not be installed, so nothing is restored or saved in this step"
  write_result available false
fi
rm -f "$log"
