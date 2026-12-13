#!/usr/bin/env bash
# Proves capability_lib.sh offline: ci_root names the repository root from the
# library's own place, as_root reads the prefix from an override and defaults to
# sudo, run_env_file names the run's env file only when RUNNER_TEMP is there,
# write_result appends key=value lines to the file RESULT_FILE names and does
# nothing without it, a value of several lines gets the delimiter form and no
# environment line, a capability's result is exported into the run's env file by
# the name of its folder and key, walk_entries reads a packed list and refuses a
# malformed one, and walk_values walks a list: a group per value, install then
# remove, the time limit per value, going on after a failure, one error line per
# failed value, the free-disk preflight against the stated capacity, the cost
# check against the stated figures, the table of results on standard output and
# as markdown, and the exit status.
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
mkdir -p "$work/tool/ci" "$work/actions/capabilities/ios-simulator" "$work/actions/capabilities/other" "$work/actions/run-classes"
cp "$lib" "$lib_copy"
printf '%s\n' 'set -euo pipefail' 'source "$LIB"' 'write_result "$1" "$2"' > "$work/actions/capabilities/ios-simulator/install_runtime.sh"
printf '%s\n' 'set -euo pipefail' 'source "$LIB"' 'write_result hit true' > "$work/actions/capabilities/other/tool.sh"
printf '%s\n' 'set -euo pipefail' 'source "$LIB"' 'write_result classes base' > "$work/actions/run-classes/classes.sh"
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
  bash "$work/actions/run-classes/classes.sh" > "$dir/log" 2>&1 || fail "the other action failed: $(cat "$dir/log")"
[ "$(cat "$dir/out")" = "classes=base" ] || fail "an action that is not a capability lost its result line"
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

# ── walk_entries ──

got="$(walk_entries '15.2:9:0,16.4:5:-3,18.6' | tr '\t' ' ' | tr '\n' ';')"
[ "$got" = "15.2 9 0;16.4 5 -3;18.6 - -;" ] ||
  fail "walk_entries gave '$got'"
ok "walk_entries reads a packed list, with a figure of its own or none"

walk_entries 'ok:1:2,bad name:1:1' > /dev/null 2> "$dir/err" && fail "a value with a space was accepted"
grep -F 'names no value' "$dir/err" > /dev/null || fail "the bad value was not named: $(cat "$dir/err")"
walk_entries 'ok:1:2,other:x:1' > /dev/null 2> "$dir/err" && fail "minutes that are no number were accepted"
grep -F 'states "x" minutes' "$dir/err" > /dev/null || fail "the bad minutes were not named: $(cat "$dir/err")"
walk_entries 'ok:1:2,other:1:x' > /dev/null 2> "$dir/err" && fail "disk that is no number was accepted"
grep -F 'states "x" gigabytes' "$dir/err" > /dev/null || fail "the bad disk figure was not named: $(cat "$dir/err")"
ok "walk_entries names an entry it cannot read and fails"

# ── walk_values ──
# The free space is scripted, so the measurement is proven without a disk to
# fill: the runner script below redefines walk_free_gb to read the next number
# of $WALK_STATE/free on every call, and WALK_LIMIT_UNIT of 1 makes one stated
# minute one second, so a limit is tested in seconds.
runner="$dir/walk_runner.sh"
cat > "$runner" <<'RUNNER'
set -uo pipefail
# shellcheck source=/dev/null
source "$LIB"
# The counter lives in a file: walk_free_gb is called inside a command
# substitution, so a shell variable would restart at every call.
walk_free_gb() {
  local n
  n=$(cat "$WALK_STATE/step")
  n=$((n + 1))
  printf '%s' "$n" > "$WALK_STATE/step"
  sed -n "${n}p" "$WALK_STATE/free"
}
thing_install() {
  echo "install $1" >> "$WALK_STATE/calls"
  case "$1" in
    slow) sleep 30 ;;
    bad) echo "install fails" >&2; return 1 ;;
  esac
  sleep 1
}
thing_remove() {
  echo "remove $1 $2" >> "$WALK_STATE/calls"
  [ "$1" != stuck ]
}
walk_values "${LIST:-}" thing_install thing_remove
RUNNER

# walk_case <name> <free sequence> <list> [VAR=value ...]: runs the walker
# through the script above; sets $status, $walk_state, $out, $err.
walk_case() {
  local name="$1" frees="$2" list="$3"
  shift 3
  walk_state="$dir/walk-$name"
  mkdir -p "$walk_state"
  : > "$walk_state/calls"
  printf '0' > "$walk_state/step"
  printf '%s\n' $frees > "$walk_state/free"
  status=0
  env LIB="$lib" WALK_STATE="$walk_state" LIST="$list" \
    CAPACITY_GB="${capacity:-}" WALK_SUBJECT=thing WALK_LIMIT_UNIT=1 \
    WALK_VALUE_LIMIT=2 "$@" \
    bash "$runner" > "$walk_state/out" 2> "$walk_state/err" || status=$?
  out="$walk_state/out"
  err="$walk_state/err"
}

walk_case simple "10 10 9" 'a:1:0,b:1:0'
[ "$(cut -d' ' -f1-2 "$walk_state/calls" | tr '\n' ' ')" = "install a remove a install b remove b " ] ||
  { cat "$walk_state/calls"; fail "the values did not run in order"; }
grep -F '::group::thing a' "$out" > /dev/null || fail "a value has no log group"
grep -E '^a +ok +[0-9]+ +0$' "$out" > /dev/null || { cat "$out"; fail "the table holds no row for a"; }
[ "$status" = 0 ] || fail "a clean walk exited $status"
ok "walk_values runs each value in a group, install then remove, and ends 0"

# The caller's own names stay its own: a global the install step reads keeps the
# caller's value, whatever names the walker uses inside.
cat > "$dir/walk-names.sh" <<'NAMES'
set -euo pipefail
source "$LIB"
limit=caller-limit value=caller-value result=caller-result
walk_free_gb() { echo 10; }
step_in() { echo "$limit $value $result" >> "$NAMES_OUT"; }
step_out() { :; }
walk_values 'a:1:0' step_in step_out > /dev/null
NAMES
: > "$dir/walk-names.out"
env LIB="$lib" NAMES_OUT="$dir/walk-names.out" WALK_LIMIT_UNIT=1 bash "$dir/walk-names.sh" || fail "the names walk exited non-zero"
[ "$(cat "$dir/walk-names.out")" = "caller-limit caller-value caller-result" ] ||
  { cat "$dir/walk-names.out"; fail "the walker hid the caller's own names"; }
ok "the walker's names never hide a name of the caller's install or remove step"

walk_case failing "10 10 10 10 10" 'bad,b:1:0'
[ "$(grep -c '^install ' "$walk_state/calls")" = 2 ] ||
  { cat "$walk_state/calls"; fail "a failing value stopped the next one"; }
grep -F 'thing bad: failed' "$err" > /dev/null ||
  { cat "$err"; fail "the failing value was not named by one error line"; }
grep -E '^bad +failed' "$out" > /dev/null || fail "the failure is not in the table"
[ "$status" = 1 ] || fail "a walk with a failure exited $status, want 1"
ok "a value that fails is named and recorded, the next still runs, and the exit is 1"

walk_case slow "10 10 10 10" 'slow,b:1:0'
[ "$status" = 1 ] || fail "a value that hung exited $status, want 1"
grep -E '^slow +timed out after 2s' "$out" > /dev/null ||
  { cat "$out"; fail "the hung value is not recorded as timed out"; }
grep -F 'did not end in 2 seconds' "$err" > /dev/null ||
  { cat "$err"; fail "the end of the hung command was not said"; }
[ "$(grep -c '^install b' "$walk_state/calls")" = 1 ] || fail "the value after a hung one did not run"
ok "a value that runs out of its time is ended at the limit and the walk goes on"

capacity=99 walk_case small "10" 'a:1:0'
[ "$status" = 1 ] || fail "a machine under its stated capacity exited $status, want 1"
grep -F 'has 10 GB free, under the 99 GB' "$err" > /dev/null ||
  { cat "$err"; fail "the free space and the capacity were not both named"; }
[ ! -s "$walk_state/calls" ] || fail "a machine too small still walked a value"
ok "free disk under the stated capacity is one clear error that names both numbers"

capacity=''
walk_case costly "10 2" 'a:1:0'
grep -F 'left 8 GB against 0 GB' "$err" > /dev/null ||
  { cat "$err"; cat "$out"; fail "a value that left more disk than it said passed"; }
[ "$status" = 1 ] || fail "a value over its stated disk exited $status, want 1"
ok "a value that leaves disk past twice its figure plus the noise fails by name"

capacity=''
walk_case cheap "10 4" 'a:1:2'
[ "$status" = 0 ] || { cat "$err"; fail "a value within twice its stated disk failed: $status"; }
ok "a value that leaves its figure plus the noise still passes"

capacity=''
walk_case stuck "10 10 10" 'stuck:1:0'
grep -E '^stuck +ok, not removed' "$out" > /dev/null ||
  { cat "$out"; fail "a value that was not removed is not recorded"; }
[ "$status" = 1 ] || fail "a value that stayed behind exited $status, want 1"
ok "a value the remove step could not take away is recorded and fails the walk"

capacity=''
walk_case empty "10" ''
grep -F "names no value" "$out" > /dev/null || { cat "$out"; fail "an empty list said nothing"; }
[ "$status" = 0 ] || fail "an empty list exited $status, want 0"
ok "a list with no value says so and ends well"

capacity=''
walk_case markdown "10 10 10" 'a:1:0' GITHUB_STEP_SUMMARY="$dir/summary.md"
grep -F '### Values walked on one machine' "$dir/summary.md" > /dev/null ||
  { cat "$dir/summary.md"; fail "the step summary has no heading"; }
grep -E '^[|] a [|] ok [|] [0-9]+ [|] 0 [|]$' "$dir/summary.md" > /dev/null ||
  fail "the step summary holds no row for a: $(cat "$dir/summary.md")"
ok "the table goes to the step summary as markdown when the file is named"

rm -f "$dir/summary.md"
capacity=''
walk_case nomarkdown "10 10" 'a:1:0'
[ ! -e "$dir/summary.md" ] || fail "a step summary was written with GITHUB_STEP_SUMMARY unset"
ok "nothing goes to a step summary that was not asked for"

walk_case nolist "10" 'not a list:1'
[ "$status" = 2 ] || fail "a malformed list exited $status, want 2"
ok "a malformed list stops the walk before anything runs"

echo "capability_lib_test: all cases pass"
