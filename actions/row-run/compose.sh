#!/usr/bin/env bash
# Writes the run script: `flutter doctor -v` immediately before `make <target>`,
# or only the make line for a row that installs no Flutter SDK.
#
# The run command is authored once, here. The direct path, the emulator path and
# the virtual machine path all execute the file this writes, so the three can
# never drift: doctor always runs against the fully set-up environment
# (a live emulator on Android, the host elsewhere) on the line right before make.
#
# The words for make are read by the written script from the file check_make_args.sh
# made, one word per line, and handed to make separately. That file's path is
# written into the script text ($RUNNER_TEMP is the runner's, never the caller's),
# so the emulator's fresh shell needs no environment for it.
#
# Env: RUNNER_TEMP (the folder of make-args.txt), INPUTS_ENV_FILE (the env-file
# output of actions/row-setup, may be empty; the written script sources it),
# ROW_FVM (the row's fvm key; `false` writes no DART line and no doctor).
#
# Override for the offline test (compose_test.sh); its default is what a runner uses,
# so nothing changes when it is unset:
#   RUN_SCRIPT   the file to write (default /tmp/make-run.sh)
set -eo pipefail

out="${RUN_SCRIPT:-/tmp/make-run.sh}"

printf '#!/usr/bin/env bash\nARGS_FILE=%q\n' "$RUNNER_TEMP/make-args.txt" > "$out"
# The tools this action's ci tree holds: a row's make target runs them through
# the package's tool/ci_tool.sh with this tree in place of a fetch. A virtual
# machine syncs the tree to the same path, so the path holds there too.
ci_root="$(cd "$(dirname "$0")/../.." && pwd)"
printf 'export CI_TOOL_ROOT=%q\n' "$ci_root" >> "$out"
# A row's make target runs the pinned Dart: the fvm step installs it, and a
# Makefile's `DART ?= dart` takes this value, unless it assigns DART itself. A row
# with fvm: false installed no SDK, so it gets neither the line nor doctor.
if [ "${ROW_FVM:-true}" != false ]; then
  printf '%s\n' 'export DART="fvm dart"' >> "$out"
fi
# What setup's capabilities made (the cargo settings, FAT_VOLUME_PATH):
# export lines, read here because a capability may not write GITHUB_ENV.
if [ -n "$INPUTS_ENV_FILE" ]; then
  printf '. %q\n' "$INPUTS_ENV_FILE" >> "$out"
fi
cat >> "$out" << 'EOF'
set -uo pipefail
args=()
while IFS= read -r line; do args+=("$line"); done < "$ARGS_FILE"
EOF
if [ "${ROW_FVM:-true}" != false ]; then
  cat >> "$out" << 'EOF'
echo "::group::flutter doctor -v"
fvm flutter doctor -v || true
echo "::endgroup::"
EOF
fi
cat >> "$out" << 'EOF'
make "$1" "${args[@]+"${args[@]}"}"
EOF
chmod +x "$out"
