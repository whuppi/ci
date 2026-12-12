#!/usr/bin/env bash
# Proves capability_lib.sh offline: ci_root names the repository root from the
# library's own place, as_root reads the prefix from an override and defaults to
# sudo, run_env_file names the run's env file only when RUNNER_TEMP is there,
# write_result appends key=value lines to the file RESULT_FILE names and does
# nothing without it, a value of several lines gets the delimiter form and no
# environment line, and a capability's result is exported into the run's env
# file by the name of its folder and key.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
lib="$here/capability_lib.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# shellcheck source=/dev/null
source "$lib"

[ "$(ci_root)" = "$root" ] || fail "ci_root printed '$(ci_root)', expected '$root'"
ok "ci_root is the repository root"

mkdir -p "$dir/copy/tool/ci"
cp "$lib" "$dir/copy/tool/ci/"
got="$(bash -c 'source "$1"; ci_root' _ "$dir/copy/tool/ci/capability_lib.sh")"
[ "$got" = "$(cd "$dir/copy" && pwd)" ] || fail "ci_root of a copy printed '$got'"
ok "ci_root follows the library to wherever it lies"

unset DEMO_AS_ROOT
[ "$(as_root DEMO)" = sudo ] || fail "the default prefix is not sudo"
ok "as_root defaults to sudo"

export DEMO_AS_ROOT=""
[ -z "$(as_root DEMO)" ] || fail "an empty override did not give an empty prefix"
ok "as_root: an override that is set and empty runs the command as the caller"

export DEMO_AS_ROOT="doas -n"
[ "$(as_root DEMO)" = "doas -n" ] || fail "the override was not read"
ok "as_root reads <CAPABILITY>_AS_ROOT"
unset DEMO_AS_ROOT

export RESULT_FILE="$dir/out"
: > "$RESULT_FILE"
write_result version 1.2.3
write_result path "/a b/c"
[ "$(cat "$RESULT_FILE")" = "$(printf 'version=1.2.3\npath=/a b/c')" ] || fail "result lines wrong: $(cat "$RESULT_FILE")"
ok "write_result appends key=value lines"

: > "$RESULT_FILE"
write_result paths "$(printf 'one\ntwo')"
want="$(printf 'paths<<__RESULT_paths__\none\ntwo\n__RESULT_paths__')"
[ "$(cat "$RESULT_FILE")" = "$want" ] || fail "multi-line result wrong: $(cat "$RESULT_FILE")"
ok "write_result gives a value of several lines the delimiter form"

: > "$RESULT_FILE"
write_result empty ""
[ "$(cat "$RESULT_FILE")" = "empty=" ] || fail "an empty value gave: $(cat "$RESULT_FILE")"
ok "write_result keeps a key with an empty value"

unset RESULT_FILE
write_result a b
[ ! -e "$dir/a" ] || fail "something was written without RESULT_FILE"
ok "write_result does nothing when RESULT_FILE is unset"

# ── the run's env file ──
unset RESULT_FILE
mkdir -p "$dir/temp"
[ "$(RUNNER_TEMP="$dir/temp" run_env_file)" = "$dir/temp/run-env.sh" ] || fail "run_env_file did not name the file of RUNNER_TEMP"
ok "run_env_file names \$RUNNER_TEMP/run-env.sh"

( unset RUNNER_TEMP; run_env_file > /dev/null ) && fail "run_env_file answered without RUNNER_TEMP"
[ -z "$(unset RUNNER_TEMP; run_env_file 2>/dev/null || true)" ] || fail "run_env_file printed a path without RUNNER_TEMP"
ok "run_env_file fails, printing nothing, when RUNNER_TEMP is unset"

# A script of a capability folder, at the depth an action's script lies, and the
# run's env file. cap_run <script> <key> <value>: one result, in a clean temp.
work="$dir/work/ci"
lib_copy="$work/tool/ci/capability_lib.sh"
mkdir -p "$work/tool/ci" "$work/actions/capabilities/ios-simulator" "$work/actions/capabilities/other" "$work/actions/matrix-filter"
cp "$lib" "$lib_copy"
printf '%s\n' 'set -euo pipefail' 'source "$LIB"' 'write_result "$1" "$2"' > "$work/actions/capabilities/ios-simulator/install_runtime.sh"
printf '%s\n' 'set -euo pipefail' 'source "$LIB"' 'write_result hit true' > "$work/actions/capabilities/other/tool.sh"
printf '%s\n' 'set -euo pipefail' 'source "$LIB"' 'write_result match true' > "$work/actions/matrix-filter/decide.sh"
env_file="$dir/temp/run-env.sh"
mkdir -p "$dir/temp"
: > "$dir/out"
cap_run() {
  rm -f "$env_file"
  env -i PATH="$PATH" LIB="$lib_copy" RUNNER_TEMP="$dir/temp" RESULT_FILE="$dir/out" \
    bash "$work/actions/capabilities/$1/$2" "${3:-}" "${4:-}" > "$dir/log" 2>&1 || fail "$1/$2: the script failed: $(cat "$dir/log")"
}

cap_run ios-simulator install_runtime.sh udid '0F0E-AB CD'
[ "$(cat "$env_file")" = 'export IOS_SIMULATOR_UDID=0F0E-AB\ CD' ] ||
  fail "the env file holds '$(cat "$env_file")', wanted the export of IOS_SIMULATOR_UDID quoted"
ok "a capability's result is exported to the run's env file by folder and key"

# shellcheck source=/dev/null
( unset IOS_SIMULATOR_UDID; . "$env_file"; [ "$IOS_SIMULATOR_UDID" = '0F0E-AB CD' ] ) ||
  fail "sourcing the env file did not give the value back"
ok "the export line reads back as the value it was given"

# A capability's result also names the folder the script lives in when the path is
# relative, as a workflow of this repository writes it.
rm -f "$env_file"
env -i PATH="$PATH" LIB="$lib_copy" RUNNER_TEMP="$dir/temp" RESULT_FILE="$dir/out" \
  bash -c "cd '$work' && bash actions/capabilities/ios-simulator/install_runtime.sh udid 0F0E" > "$dir/log" 2>&1 || fail "a relative call failed: $(cat "$dir/log")"
[ "$(cat "$env_file")" = 'export IOS_SIMULATOR_UDID=0F0E' ] || fail "a relative call gave '$(cat "$env_file")'"
ok "a script called by a relative path exports the same name"

cap_run ios-simulator install_runtime.sh cache-hit true
[ "$(cat "$env_file")" = 'export IOS_SIMULATOR_CACHE_HIT=true' ] ||
  fail "the key of a hyphen gave '$(cat "$env_file")'"
ok "an underscore stands for a hyphen in the key"

cap_run other tool.sh
[ "$(cat "$env_file")" = 'export OTHER_HIT=true' ] ||
  fail "a script of a folder under the capability's gave '$(cat "$env_file")'"
ok "a script of a folder under the capability's names the capability's folder"

: > "$dir/out"
cap_run ios-simulator install_runtime.sh paths "$(printf 'one\ntwo')"
[ ! -e "$env_file" ] || fail "a value of several lines was exported: $(cat "$env_file")"
[ "$(cat "$dir/out")" = "$(printf 'paths<<__RESULT_paths__\none\ntwo\n__RESULT_paths__')" ] ||
  fail "a value of several lines lost its result line: $(cat "$dir/out")"
ok "a value of several lines goes to the result file alone"

: > "$dir/out"
rm -f "$env_file"
env -i PATH="$PATH" LIB="$lib_copy" RUNNER_TEMP="$dir/temp" RESULT_FILE="$dir/out" \
  bash "$work/actions/matrix-filter/decide.sh" > "$dir/log" 2>&1 || fail "the other action failed: $(cat "$dir/log")"
[ "$(cat "$dir/out")" = "match=true" ] || fail "an action that is not a capability lost its result line"
[ ! -e "$env_file" ] || fail "an action that is not a capability was exported: $(cat "$env_file")"
ok "a result of an action that is not a capability reaches no target"

rm -f "$env_file"
env -i PATH="$PATH" LIB="$lib_copy" RESULT_FILE="$dir/out" \
  bash "$work/actions/capabilities/ios-simulator/install_runtime.sh" version 18.6 > "$dir/log" 2>&1 || fail "the run without RUNNER_TEMP failed: $(cat "$dir/log")"
[ ! -e "$env_file" ] || fail "a run with no RUNNER_TEMP wrote an env file"
ok "with no RUNNER_TEMP the result reaches the result file only"

# A RUNNER_TEMP that names no folder is the same case: an offline test gives one,
# and no capability may fail because a target's environment has nowhere to live.
env -i PATH="$PATH" LIB="$lib_copy" RUNNER_TEMP="$dir/now-here" RESULT_FILE="$dir/out" \
  bash "$work/actions/capabilities/ios-simulator/install_runtime.sh" version 18.6 > "$dir/log" 2>&1 || fail "a RUNNER_TEMP with no folder failed the script: $(cat "$dir/log")"
[ ! -e "$dir/now-here" ] || fail "a RUNNER_TEMP with no folder was made"
ok "a RUNNER_TEMP that names no folder exports nothing and does not fail the script"

# A folder that takes no line is named, and the capability still ends well: the
# result reached the workflow, and a target that cannot see it says so itself.
mkdir -p "$dir/locked"
chmod 555 "$dir/locked"
env -i PATH="$PATH" LIB="$lib_copy" RUNNER_TEMP="$dir/locked" RESULT_FILE="$dir/out" \
  bash "$work/actions/capabilities/ios-simulator/install_runtime.sh" version 18.6 > "$dir/log" 2>&1 || fail "a folder that took no line failed the script: $(cat "$dir/log")"
grep -F "run-env.sh took no line, so the make target will not see version" "$dir/log" > /dev/null || fail "the unwritable env file was not named: $(cat "$dir/log")"
chmod 755 "$dir/locked"
ok "an env file that cannot be written is named on the log, and the script ends well"

echo "capability_lib_test: all cases pass"
