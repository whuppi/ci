#!/usr/bin/env bash
# Writes the run's one env file, $RUNNER_TEMP/run-env.sh, and names it in the
# file RESULT_FILE names as file=<path> (the action sets it to GITHUB_OUTPUT).
#
# Capabilities may not write GITHUB_ENV, so what a make target must see goes
# into this file; actions/run sources it before the target. In the environment:
#   RUNNER_TEMP     the folder of the file
#   RUST_ENV_FILE   the rust capability's env file, or empty: a line that
#                   sources it is written when it is set
#   FAT_VOLUME      the fat-volume capability's mounted folder, or empty: an
#                   export FAT_VOLUME=<path> line is written when it is set
#   FVM_FLOOR_DART, FVM_FLOOR_FLUTTER   the programs of the fvm capability's
#                   floor SDK, or empty: an export line for each is written
#                   when it is set
#   RESULT_FILE     the file that receives file=<path>
# The file is always written, empty when none is set.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

file="${RUNNER_TEMP:?}/run-env.sh"
: > "$file"
if [ -n "${RUST_ENV_FILE:-}" ]; then
  printf '. %q\n' "$RUST_ENV_FILE" >> "$file"
fi
if [ -n "${FAT_VOLUME:-}" ]; then
  printf 'export FAT_VOLUME=%q\n' "$FAT_VOLUME" >> "$file"
fi
if [ -n "${FVM_FLOOR_DART:-}" ]; then
  printf 'export FVM_FLOOR_DART=%q\n' "$FVM_FLOOR_DART" >> "$file"
fi
if [ -n "${FVM_FLOOR_FLUTTER:-}" ]; then
  printf 'export FVM_FLOOR_FLUTTER=%q\n' "$FVM_FLOOR_FLUTTER" >> "$file"
fi
write_result file "$file"
