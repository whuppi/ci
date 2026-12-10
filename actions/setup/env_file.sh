#!/usr/bin/env bash
# Writes the run's one env file, $RUNNER_TEMP/run-env.sh, and names it on the
# step's output file as file=<path>.
#
# Capabilities may not write GITHUB_ENV, so what a make target must see goes
# into this file; actions/run sources it before the target. In the environment:
#   RUNNER_TEMP     the folder of the file
#   RUST_ENV_FILE   the rust capability's env file, or empty: a line that
#                   sources it is written when it is set
#   FAT_VOLUME      the fat-volume capability's mounted folder, or empty: an
#                   export FAT_VOLUME=<path> line is written when it is set
#   GITHUB_OUTPUT   the file that receives file=<path>
# The file is always written, empty when neither is set.
set -euo pipefail

file="${RUNNER_TEMP:?}/run-env.sh"
: > "$file"
if [ -n "${RUST_ENV_FILE:-}" ]; then
  printf '. %q\n' "$RUST_ENV_FILE" >> "$file"
fi
if [ -n "${FAT_VOLUME:-}" ]; then
  printf 'export FAT_VOLUME=%q\n' "$FAT_VOLUME" >> "$file"
fi
echo "file=$file" >> "${GITHUB_OUTPUT:?}"
