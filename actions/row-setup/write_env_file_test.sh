#!/usr/bin/env bash
# Proves write_env_file.sh offline: the file is always written and holds a line
# that sources the rust capability's file only when there is one, quoted so that a
# path with spaces or a dollar sign survives being sourced; a result write_result
# put in the file before this step ran stays in it, which is how the fat-volume
# folder and the floor SDK's programs reach the target now; the step output names
# the file.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# run [VAR=value...]: runs the script with a clean temp and output file.
run() {
  rm -rf "$dir/temp"; mkdir -p "$dir/temp"; : > "$dir/output"
  env -u RUST_ENV_FILE -u RUNNER_OS RUNNER_TEMP="$dir/temp" RESULT_FILE="$dir/output" "$@" bash "$here/write_env_file.sh"
  grep -Fx "file=$dir/temp/run-env.sh" "$dir/output" > /dev/null || fail "the output does not name the file"
}

run
[ -f "$dir/temp/run-env.sh" ] && [ ! -s "$dir/temp/run-env.sh" ] || fail "nothing set: the file is missing or not empty"
ok "nothing set: an empty file, named on the output"

printf 'export CARGO_HOME=/somewhere\n' > "$dir/rust env.sh"
run RUST_ENV_FILE="$dir/rust env.sh"
[ "$(wc -l < "$dir/temp/run-env.sh" | tr -d ' ')" = 1 ] || fail "rust only: not one line"
( unset CARGO_HOME; . "$dir/temp/run-env.sh"; [ "$CARGO_HOME" = /somewhere ] ) || fail "rust only: sourcing it does not source the rust file"
ok "rust only: the line sources the rust file, even with a space in its path"

# What the capabilities left behind is this file's content too: write_result wrote
# it as their steps ran, and this step is the last one.
rm -rf "$dir/temp"; mkdir -p "$dir/temp"
{
  printf 'export FAT_VOLUME_PATH=%q\n' '/tmp/a b/$HOME/it'"'"'s'
  printf 'export FVM_FLOOR_DART=%q\n' '/home/a b/$HOME/dart'
  printf 'export FVM_FLOOR_FLUTTER=%q\n' '/home/a b/flutter'
  printf 'export IOS_SIMULATOR_UDID=%q\n' '0F0E-AB CD'
} > "$dir/temp/run-env.sh"
: > "$dir/output"
env RUST_ENV_FILE="$dir/rust env.sh" RUNNER_TEMP="$dir/temp" RESULT_FILE="$dir/output" bash "$here/write_env_file.sh" > /dev/null
(
  unset FAT_VOLUME_PATH FVM_FLOOR_DART FVM_FLOOR_FLUTTER IOS_SIMULATOR_UDID CARGO_HOME
  # shellcheck source=/dev/null
  . "$dir/temp/run-env.sh"
  [ "$FAT_VOLUME_PATH" = '/tmp/a b/$HOME/it'"'"'s' ] || exit 1
  [ "$FVM_FLOOR_DART" = '/home/a b/$HOME/dart' ] || exit 2
  [ "$FVM_FLOOR_FLUTTER" = '/home/a b/flutter' ] || exit 3
  [ "$IOS_SIMULATOR_UDID" = '0F0E-AB CD' ] || exit 4
  [ "$CARGO_HOME" = /somewhere ] || exit 5
) || fail "a capability's result did not survive the last step, or the rust line is lost"
ok "the results write_result put in the file reach the target beside the rust line"

# A name this script no longer writes is not invented: only the capability makes it.
rm -rf "$dir/temp"; mkdir -p "$dir/temp"; : > "$dir/output"
env FAT_VOLUME=/mnt/x FVM_FLOOR_DART=/x/dart RUNNER_TEMP="$dir/temp" RESULT_FILE="$dir/output" bash "$here/write_env_file.sh" > /dev/null
[ ! -s "$dir/temp/run-env.sh" ] || fail "a variable this script no longer owns was written: $(cat "$dir/temp/run-env.sh")"
ok "FAT_VOLUME and the floor SDK are no longer this step's to write"

# Windows: TEMP and TMP name a folder under RUNNER_TEMP, which exists; other
# systems keep theirs.
run RUNNER_OS=Windows
[ -d "$dir/temp/tmp" ] || fail "Windows: the temp folder under RUNNER_TEMP was not made"
( unset TEMP TMP; . "$dir/temp/run-env.sh"; [ "$TEMP" = "$dir/temp/tmp" ] && [ "$TMP" = "$dir/temp/tmp" ] ) || fail "Windows: TEMP and TMP do not name the folder under RUNNER_TEMP"
ok "Windows: TEMP and TMP move to a folder under RUNNER_TEMP"
run RUNNER_OS=Linux
! grep -qE 'TEMP|TMP' "$dir/temp/run-env.sh" || fail "Linux: TEMP or TMP was written"
ok "Linux and macOS keep their own temp folder"

if env -u RUNNER_TEMP RESULT_FILE="$dir/output" bash "$here/write_env_file.sh" 2>/dev/null; then fail "no RUNNER_TEMP: the script did not fail"; fi
ok "a missing RUNNER_TEMP fails"
echo "write_env_file_test: all cases pass"
