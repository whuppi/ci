#!/usr/bin/env bash
# Writes system=<os>-<arch> of the runner, in lower case, for the name of an archive.
#
# An expression of a workflow has no function for lower case, and the name of an
# archive takes nothing else (runner_system of capability_lib.sh).
#
# Usage: RUNNER_OS=<os> RUNNER_ARCH=<arch> RESULT_FILE=<file> runner_system.sh
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/capability_lib.sh"
write_result system "$(runner_system)"
