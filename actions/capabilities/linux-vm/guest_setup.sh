#!/usr/bin/env bash
# Runs the capability scripts a row asked for inside the virtual machine, then
# writes the env file the run sources before the make target.
#
# run_row_in_vm.sh calls it in the guest, after the repository's own tool/ and
# actions/ folders were copied in at the same paths, and before the make
# target. Each key named on the command line has one line in the table below;
# a key with no line is refused before anything runs. The scripts run in the
# table's order, each as a runner would run it: RUNNER_OS=Linux,
# RUNNER_ARCH=X64, RUNNER_TEMP a folder of the guest, and a RESULT_FILE of its
# own. What a script hands on through its result lines, and what its action
# would write to GITHUB_PATH or GITHUB_ENV as a literal, goes into the one env
# file: a line that is a path joins PATH, any other becomes an exported
# variable. A script that fails stops the run: the env file is left empty and
# the exit code is 1.
#
# The table, one line per capability, fields separated by |:
#   key | script, from the repository root | how the row's value reaches it | results
# The value of the row's key is in ROW_<KEY> (the key in upper case, _ for -).
#   floor       INPUTS_FLOOR=<value>, empty when the value is true
#   kind        INPUTS_KIND=<value>
#   args:<word> the script's arguments are <word>, the value is not passed
# A result is <result line name>=<variable>; PATH puts the value in front of
# the path. A - means none.
#
# Input by environment:
#   LINUX_VM_GUEST_DIR   the guest's state folder (required): the env file
#                        env.sh, the runner's temp folder runner-temp and each
#                        script's result file result-<key>.txt live there
#   ROW_<KEY>            the row's value of each key asked
# Overrides for the offline test (guest_setup_test.sh); each default is what a
# guest uses, so nothing changes when they are unset:
#   LINUX_VM_CI_ROOT     the repository root (default found from this file)
#
# Usage: guest_setup.sh --list | <key>...
#   --list  prints the keys of the table, one per line, and exits
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
root="${LINUX_VM_CI_ROOT:-$(ci_root)}"

table() {
  cat <<'TABLE'
chrome|actions/capabilities/chrome/install_chrome.sh|floor|-
fvm-floor|actions/capabilities/fvm/fvm.sh|floor|floor-dart=FVM_FLOOR_DART floor-flutter=FVM_FLOOR_FLUTTER
rust|actions/capabilities/rust/guest_rust.sh|floor|path=PATH
firefox|actions/capabilities/firefox/install_firefox.sh|floor|executable=FIREFOX_EXECUTABLE driver-dir=PATH
headless-display|tool/ci/apt_install.sh|args:xvfb|-
fat-volume|actions/capabilities/fat-volume/make_volume.sh|kind|path=FAT_VOLUME
TABLE
}

if [ "${1:-}" = --list ]; then
  table | cut -d'|' -f1
  exit 0
fi
[ $# -gt 0 ] || { echo "usage: guest_setup.sh --list | <key>..." >&2; exit 2; }

state="${LINUX_VM_GUEST_DIR:?guest_setup.sh: LINUX_VM_GUEST_DIR is not set}"
env_file="$state/env.sh"
temp="$state/runner-temp"

for key in "$@"; do
  if ! table | cut -d'|' -f1 | grep -x -F -- "$key" >/dev/null; then
    echo "::error::linux-vm: $key has no line in the guest's table, so it cannot run inside the machine" >&2
    exit 1
  fi
done

mkdir -p "$state" "$temp"
: > "$env_file"

# result_of <file> <name>: the last value of a result line.
result_of() {
  sed -n "s/^$2=//p" "$1" | tail -n 1
}

exports=""
while IFS='|' read -r key script mode results; do
  asked=false
  for want in "$@"; do
    if [ "$want" = "$key" ]; then asked=true; fi
  done
  $asked || continue

  var="ROW_$(printf '%s' "$key" | tr 'a-z-' 'A-Z_')"
  value="${!var:-}"
  inputs=()
  args=()
  case "$mode" in
    floor) if [ "$value" != true ]; then inputs+=("INPUTS_FLOOR=$value"); fi ;;
    kind) inputs+=("INPUTS_KIND=$value") ;;
    args:*) args+=("${mode#args:}") ;;
  esac

  result="$state/result-$key.txt"
  : > "$result"
  echo "linux-vm: guest setup: $key"
  status=0
  # The script reads nothing from this loop's table.
  env RUNNER_OS=Linux RUNNER_ARCH=X64 RUNNER_TEMP="$temp" RESULT_FILE="$result" \
    ${inputs[@]+"${inputs[@]}"} bash "$root/$script" ${args[@]+"${args[@]}"} < /dev/null || status=$?
  if [ "$status" -ne 0 ]; then
    echo "::error::linux-vm: guest setup: $key failed with exit $status" >&2
    exit 1
  fi

  for pair in $results; do
    [ "$pair" != - ] || continue
    got="$(result_of "$result" "${pair%%=*}")"
    if [ -z "$got" ]; then
      echo "::error::linux-vm: guest setup: $key left no ${pair%%=*} result" >&2
      exit 1
    fi
    if [ "${pair#*=}" = PATH ]; then
      exports="$exports$(printf 'export PATH=%q:"$PATH"' "$got")"$'\n'
    else
      exports="$exports$(printf 'export %s=%q' "${pair#*=}" "$got")"$'\n'
    fi
  done
done < <(table)

printf '%s' "$exports" > "$env_file"
echo "linux-vm: guest setup done: $*"
