#!/usr/bin/env bash
# Proves write_env_file.sh offline: the file is always written, holds a line that
# sources the rust capability's file only when there is one, and an export of
# FAT_VOLUME only when a volume was made, an export of FVM_FLOOR_DART and
# FVM_FLOOR_FLUTTER only when the floor SDK was installed, quoted so that a path
# with spaces or a dollar sign survives being sourced; the step output names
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
  env -u RUST_ENV_FILE -u FAT_VOLUME -u FVM_FLOOR_DART -u FVM_FLOOR_FLUTTER RUNNER_TEMP="$dir/temp" RESULT_FILE="$dir/output" "$@" bash "$here/write_env_file.sh"
  grep -Fx "file=$dir/temp/run-env.sh" "$dir/output" >/dev/null || fail "the output does not name the file"
}

run
[ -f "$dir/temp/run-env.sh" ] && [ ! -s "$dir/temp/run-env.sh" ] || fail "neither set: the file is missing or not empty"
ok "neither set: an empty file, named on the output"

printf 'export CARGO_HOME=/somewhere\n' > "$dir/rust env.sh"
run RUST_ENV_FILE="$dir/rust env.sh"
[ "$(wc -l < "$dir/temp/run-env.sh" | tr -d ' ')" = 1 ] || fail "rust only: not one line"
( unset CARGO_HOME; . "$dir/temp/run-env.sh"; [ "$CARGO_HOME" = /somewhere ] ) || fail "rust only: sourcing it does not source the rust file"
grep -F FAT_VOLUME "$dir/temp/run-env.sh" >/dev/null && fail "rust only: FAT_VOLUME appears"
ok "rust only: the line sources the rust file, even with a space in its path"

run FAT_VOLUME='/tmp/a b/$HOME/it'"'"'s'
( unset FAT_VOLUME; . "$dir/temp/run-env.sh"; [ "$FAT_VOLUME" = '/tmp/a b/$HOME/it'"'"'s' ] ) || fail "volume only: the path did not survive being sourced"
grep -F "rust" "$dir/temp/run-env.sh" >/dev/null && fail "volume only: a rust line appears"
ok "volume only: FAT_VOLUME survives being sourced with a space, a dollar and a quote"

run RUST_ENV_FILE="$dir/rust env.sh" FAT_VOLUME=/mnt/x
( unset CARGO_HOME FAT_VOLUME; . "$dir/temp/run-env.sh"; [ "$CARGO_HOME" = /somewhere ] && [ "$FAT_VOLUME" = /mnt/x ] ) || fail "both: one of the two is lost"
ok "both: the run sees the cargo settings and FAT_VOLUME"

run FVM_FLOOR_DART='/home/a b/$HOME/dart' FVM_FLOOR_FLUTTER='/home/a b/flutter'
( unset FVM_FLOOR_DART FVM_FLOOR_FLUTTER; . "$dir/temp/run-env.sh"; [ "$FVM_FLOOR_DART" = '/home/a b/$HOME/dart' ] && [ "$FVM_FLOOR_FLUTTER" = '/home/a b/flutter' ] ) || fail "floor: a path did not survive being sourced"
grep -F "FAT_VOLUME" "$dir/temp/run-env.sh" >/dev/null && fail "floor: a FAT_VOLUME line appears"
run FVM_FLOOR_DART=/x/dart
[ "$(wc -l < "$dir/temp/run-env.sh" | tr -d ' ')" = 1 ] || fail "floor dart only: not one line"
ok "the floor SDK's two programs are exported when set, one alone when only it is set, quoted"

if env -u RUNNER_TEMP RESULT_FILE="$dir/output" bash "$here/write_env_file.sh" 2>/dev/null; then fail "no RUNNER_TEMP: the script did not fail"; fi
ok "a missing RUNNER_TEMP fails"
echo "write_env_file_test: all cases pass"
