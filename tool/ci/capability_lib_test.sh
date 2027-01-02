#!/usr/bin/env bash
# Proves capability_lib.sh offline: ci_root names the repository root from the
# library's own place, as_root reads the prefix from an override and defaults to
# sudo, run_env_file names the run's env file only when RUNNER_TEMP is there,
# write_result appends key=value lines to the file RESULT_FILE names and does
# nothing without it, a value of several lines gets the delimiter form and no
# environment line, a capability's result is exported into the run's env file by
# the name of its folder and key, walk_entries reads a comma list and refuses a
# malformed entry, and walk_values walks a list: a group per value, install then
# remove, the two time limits as its arguments and refused when either is not a
# number, going on after a failure, one error line per failed value, the free disk after
# each value in the table of results on standard output and as markdown, and the
# exit status.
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
cp "$lib" "$here/wait_lib.sh" "$dir/copy/tool/ci/"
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

got="$(list_words "$(printf ' one two\tthree\nfour  \n\n')")"
[ "$got" = "$(printf 'one\ntwo\nthree\nfour')" ] || fail "list_words split wrong: $got"
[ -z "$(list_words '')" ] || fail "list_words printed a word for an empty list"
(cd "$dir" && : > match.a && [ "$(list_words '*.a b')" = "$(printf '*.a\nb')" ]) || fail "list_words expanded a pattern"
ok "list_words: any whitespace separates, blank lines vanish, no pattern is expanded"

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

[ "$(capability_of 'D:\a\_actions\whuppi\ci\v8.0.1\actions\capabilities\fvm/fvm.sh')" = fvm ] ||
  fail "a Windows path with backslashes names no capability: '$(capability_of 'D:\a\_actions\whuppi\ci\v8.0.1\actions\capabilities\fvm/fvm.sh' || true)'"
[ "$(capability_of /home/runner/work/_actions/whuppi/ci/v8.0.1/actions/capabilities/ios-simulator/boot.sh)" = ios-simulator ] ||
  fail "a Linux path names no capability"
[ "$(capability_of actions/capabilities/fat-volume/make_volume.sh)" = fat-volume ] || fail "a relative path names no capability"
if capability_of /x/tool/ci/upgrade.sh > /dev/null; then fail "a script outside actions/capabilities named a capability"; fi
ok "capability_of reads the capability's folder from a Windows, a Linux and a relative path, and none from elsewhere"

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
mkdir -p "$work/tool/ci" "$work/actions/capabilities/ios-simulator" "$work/actions/capabilities/other" "$work/actions/plan"
cp "$lib" "$here/wait_lib.sh" "$work/tool/ci/"
printf '%s\n' 'set -euo pipefail' 'source "$LIB"' 'write_result "$1" "$2"' > "$work/actions/capabilities/ios-simulator/install_runtime.sh"
printf '%s\n' 'set -euo pipefail' 'source "$LIB"' 'write_result hit true' > "$work/actions/capabilities/other/tool.sh"
printf '%s\n' 'set -euo pipefail' 'source "$LIB"' 'write_result classes base' > "$work/actions/plan/classes.sh"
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
  bash "$work/actions/plan/classes.sh" > "$dir/log" 2>&1 || fail "the other action failed: $(cat "$dir/log")"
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

got="$(walk_entries 'a,b2,c-1' | tr '\n' ';')"
[ "$got" = "a;b2;c-1;" ] || fail "walk_entries gave '$got'"
ok "walk_entries reads a comma list of values"

walk_entries 'ok,bad name' > /dev/null 2> "$dir/err" && fail "a value with a space was accepted"
grep -F 'is not a value' "$dir/err" > /dev/null || fail "the bad value was not named: $(cat "$dir/err")"
[ "$(grep -c . "$dir/err")" = 1 ] || fail "the good value was refused too: $(cat "$dir/err")"
walk_entries 'ok,x:1' > /dev/null 2> "$dir/err" && fail "an entry with a figure was accepted"
grep -F 'is not a value' "$dir/err" > /dev/null || fail "the figure entry was not named: $(cat "$dir/err")"
ok "walk_entries names an entry it cannot read and fails"

# ── walk_values ──
# The free space is scripted, so the table's disk column is proven without a
# disk to fill: the runner script below redefines walk_free_gb to read the next
# number of $WALK_STATE/free on every call.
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
  sleep 0.1
}
thing_remove() {
  echo "remove $1 $2" >> "$WALK_STATE/calls"
  case "$1" in
    hangrm) sleep 30 ;;
  esac
  [ "$1" != stuck ]
}
walk_values "${LIST:-}" thing_install thing_remove "${VALUE_LIMIT-}" "${REMOVE_LIMIT-}"
RUNNER

# walk_case <name> <free sequence> <list> [VAR=value ...]: runs the walker
# through the script above; sets $status, $walk_state, $out, $err. Both limits
# default to 600 seconds, so no value runs out of its time unless a case sets one.
walk_case() {
  local name="$1" frees="$2" list="$3"
  shift 3
  walk_state="$dir/walk-$name"
  mkdir -p "$walk_state"
  : > "$walk_state/calls"
  printf '0' > "$walk_state/step"
  printf '%s\n' $frees > "$walk_state/free"
  status=0
  env LIB="$lib" WALK_STATE="$walk_state" LIST="$list" WALK_SUBJECT=thing \
    VALUE_LIMIT=600 REMOVE_LIMIT=600 "$@" \
    bash "$runner" > "$walk_state/out" 2> "$walk_state/err" || status=$?
  out="$walk_state/out"
  err="$walk_state/err"
}

walk_case simple "10 9" 'a,b'
[ "$(cut -d' ' -f1-2 "$walk_state/calls" | tr '\n' ' ')" = "install a remove a install b remove b " ] ||
  { cat "$walk_state/calls"; fail "the values did not run in order"; }
grep -F '::group::thing a' "$out" > /dev/null || fail "a value has no log group"
grep -E '^a +ok +[0-9]+ +10$' "$out" > /dev/null || { cat "$out"; fail "the table holds no row for a"; }
grep -E '^b +ok +[0-9]+ +9$' "$out" > /dev/null || { cat "$out"; fail "the table holds no row for b"; }
[ "$status" = 0 ] || fail "a clean walk exited $status"
ok "walk_values runs each value in a group, install then remove, states the free disk after each, and ends 0"

# The caller's own names stay its own: a global the install step reads keeps the
# caller's value, whatever names the walker uses inside.
cat > "$dir/walk-names.sh" <<'NAMES'
set -euo pipefail
source "$LIB"
limit=caller-limit value=caller-value result=caller-result
walk_free_gb() { echo 10; }
step_in() { echo "$limit $value $result" >> "$NAMES_OUT"; }
step_out() { :; }
walk_values 'a' step_in step_out 600 600 > /dev/null
NAMES
: > "$dir/walk-names.out"
env LIB="$lib" NAMES_OUT="$dir/walk-names.out" bash "$dir/walk-names.sh" || fail "the names walk exited non-zero"
[ "$(cat "$dir/walk-names.out")" = "caller-limit caller-value caller-result" ] ||
  { cat "$dir/walk-names.out"; fail "the walker hid the caller's own names"; }
ok "the walker's names never hide a name of the caller's install or remove step"

walk_case failing "10 10 10 10" 'bad,b'
[ "$(grep -c '^install ' "$walk_state/calls")" = 2 ] ||
  { cat "$walk_state/calls"; fail "a failing value stopped the next one"; }
grep -F 'thing bad: failed' "$err" > /dev/null ||
  { cat "$err"; fail "the failing value was not named by one error line"; }
grep -E '^bad +failed' "$out" > /dev/null || fail "the failure is not in the table"
[ "$status" = 1 ] || fail "a walk with a failure exited $status, want 1"
ok "a value that fails is named and recorded, the next still runs, and the exit is 1"

walk_case limit "10 10 10 10" 'slow,b' VALUE_LIMIT=1
[ "$status" = 1 ] || fail "a value that hung exited $status, want 1"
grep -E '^slow +timed out after 1s' "$out" > /dev/null ||
  { cat "$out"; fail "the hung value is not recorded as timed out"; }
grep -F 'did not end in 1 seconds' "$err" > /dev/null ||
  { cat "$err"; fail "the end of the hung command was not said"; }
[ "$(grep -c '^install b' "$walk_state/calls")" = 1 ] || fail "the value after a hung one did not run"
ok "with a value limit a value that runs out of its time is ended and the walk goes on"

walk_case badlimit "10" 'a' VALUE_LIMIT=x
[ "$status" = 2 ] || fail "a limit that is no number exited $status, want 2"
grep -F 'the value limit is "x", not a number' "$err" > /dev/null ||
  { cat "$err"; fail "the bad limit was not named"; }
[ ! -s "$walk_state/calls" ] || fail "a bad limit still walked a value"
ok "a value limit that is no number is one clear error that runs nothing"

walk_case nolimitarg "10" 'a' VALUE_LIMIT=
[ "$status" = 2 ] || fail "a missing value limit exited $status, want 2"
[ ! -s "$walk_state/calls" ] || fail "a missing value limit still walked a value"
ok "a walk with no value limit is refused before anything runs"

walk_case stuck "10 10 10" 'stuck'
grep -E '^stuck +ok, not removed' "$out" > /dev/null ||
  { cat "$out"; fail "a value that was not removed is not recorded"; }
[ "$status" = 1 ] || fail "a value that stayed behind exited $status, want 1"
ok "a value the remove step could not take away is recorded and fails the walk"

walk_case removelimit "10 10" 'hangrm,b' REMOVE_LIMIT=1
grep -E '^hangrm +ok, not removed' "$out" > /dev/null ||
  { cat "$out"; fail "a remove step that never ends is not recorded as not removed"; }
[ "$(grep -c '^install b' "$walk_state/calls")" = 1 ] || fail "the value after a remove step that never ended did not run"
[ "$status" = 1 ] || fail "a walk whose remove step was ended exited $status, want 1"
grep -F 'did not end in 1 seconds' "$err" > /dev/null ||
  { cat "$err"; fail "the end of the remove step was not said"; }
ok "with a remove limit a remove step that never ends is ended, recorded not removed, and the walk goes on"

walk_case badremovelimit "10" 'a' REMOVE_LIMIT=x
[ "$status" = 2 ] || fail "a remove limit that is no number exited $status, want 2"
grep -F 'the remove limit is "x", not a number' "$err" > /dev/null ||
  { cat "$err"; fail "the bad remove limit was not named"; }
[ ! -s "$walk_state/calls" ] || fail "a bad remove limit still walked a value"
ok "a remove limit that is no number is one clear error that runs nothing"

walk_case empty "10" ''
grep -F "names no value" "$err" > /dev/null || { cat "$err"; fail "an empty list said nothing"; }
[ "$status" = 2 ] || fail "an empty list exited $status, want 2"
ok "a list with no value fails and says so"

walk_case nolist "10" 'not a list'
[ "$status" = 2 ] || fail "a malformed list exited $status, want 2"
[ ! -s "$walk_state/calls" ] || fail "a malformed list still walked a value"
ok "a malformed list stops the walk before anything runs"

walk_case markdown "10 10 10" 'a' GITHUB_STEP_SUMMARY="$dir/summary.md"
grep -F '### Values walked on one machine' "$dir/summary.md" > /dev/null ||
  { cat "$dir/summary.md"; fail "the step summary has no heading"; }
grep -E '^[|] a [|] ok [|] [0-9]+ [|] 10 [|]$' "$dir/summary.md" > /dev/null ||
  fail "the step summary holds no row for a: $(cat "$dir/summary.md")"
ok "the table goes to the step summary as markdown when the file is named"

rm -f "$dir/summary.md"
walk_case titlemark "10 10" 'a' WALK_TITLE="Things walked once" GITHUB_STEP_SUMMARY="$dir/summary.md"
grep -F '### Things walked once' "$dir/summary.md" > /dev/null ||
  fail "WALK_TITLE did not name the heading: $(cat "$dir/summary.md")"
rm -f "$dir/summary.md"
walk_case nomarkdown "10 10" 'a'
[ ! -e "$dir/summary.md" ] || fail "a step summary was written with GITHUB_STEP_SUMMARY unset"
ok "nothing goes to a step summary that was not asked for, and WALK_TITLE names the heading"

throwaway() { env -i PATH="$PATH" "$@" bash -c 'source "$0" && require_throwaway' "$here/capability_lib.sh" 2> "$dir/refused"; }
throwaway RUNNER_ENVIRONMENT=github-hosted || fail "a hosted runner is refused"
throwaway RUNNER_ENVIRONMENT=self-hosted CI_THROWAWAY=true || fail "a runner that says it is thrown away is refused"
for said in "RUNNER_ENVIRONMENT=self-hosted" "RUNNER_ENVIRONMENT=self-hosted CI_THROWAWAY=false" "CI_THROWAWAY="; do
  read -r -a words <<< "$said"
  ! throwaway "${words[@]}" || fail "a kept machine is let through: $said"
  grep -F 'CI_THROWAWAY=true' "$dir/refused" > /dev/null || fail "the refusal does not say what to do: $(cat "$dir/refused")"
done
! throwaway || fail "a machine that says nothing is let through"
ok "require_throwaway passes a hosted runner and one that says it is thrown away, and no other"

# The two doors: each asks before it does anything.
for action in hardware debug-ssh; do
  [[ "$(yq -r '.runs.steps[0].run' "$here/../../actions/$action/action.yml")" == *"&& require_throwaway" ]] ||
    fail "actions/$action does not ask first whose machine it is"
done
ok "actions/hardware and actions/debug-ssh ask it first"

echo "capability_lib_test: all cases pass"
