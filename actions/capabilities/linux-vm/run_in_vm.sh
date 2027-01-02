#!/usr/bin/env bash
# Runs a command in the virtual machine boot_vm.sh started.
#
# Each --sync path is copied into the guest at the same absolute path with
# rsync over ssh; the guest folder is made and owned by `runner` first, and
# .git and .dart_tool folders inside the path are left out. --sync-all is the
# same with nothing left out (a Flutter SDK is a git checkout whose tool reads
# its own .git). The command then
# runs in the guest with the working folder equal to the host's current folder
# (made in the guest when it is not there). Each word of the command reaches
# the guest quoted as one word, never as a string a shell splits again, so a
# word with a space or a semicolon stays one word. The command's output is printed
# between stop-commands (tool/ci/guest_output.sh). When the guest has a
# test-results folder in that working folder, it is copied back, read through
# before it is placed (tool/ci/take_results.sh), also when the command failed. The exit code is the command's. A copy back that fails turns
# a passing command into exit 1 and never hides a failing one.
#
# The guest's host key must be the one boot_vm.sh recorded in the state folder's
# known_hosts; the connection settings are the state folder's ssh_config.
#
# Input by environment: LINUX_VM_DIR, the state folder (default
# $RUNNER_TEMP/linux-vm, else $TMPDIR/linux-vm, else /tmp/linux-vm).
#
# Usage: run_in_vm.sh [--sync <path>]... [--sync-all <path>]... -- <command> [<word>...]
set -euo pipefail

usage() { echo "usage: $0 [--sync <path>]... [--sync-all <path>]... -- <command> [<word>...]" >&2; exit 2; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="${LINUX_VM_DIR:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/linux-vm}"
cfg="$dir/ssh_config"
[ -f "$cfg" ] || { echo "::error::linux-vm: no virtual machine in $dir; run boot_vm.sh first" >&2; exit 1; }

syncs=()
modes=()
while [ $# -gt 0 ]; do
  case "$1" in
    --sync) [ $# -ge 2 ] || usage; syncs+=("$2"); modes+=(lean); shift 2 ;;
    --sync-all) [ $# -ge 2 ] || usage; syncs+=("$2"); modes+=(all); shift 2 ;;
    --) shift; break ;;
    *) usage ;;
  esac
done
[ $# -gt 0 ] || usage

source "$here/../../../tool/ci/guard_lib.sh"
# The guest's shell start file can print before any command, once the package's code
# has run in it: every call is guarded.
guest() { guarded ssh -F "$cfg" linux-vm "$@"; }
copy() { guarded rsync -a -s -e "ssh -F $cfg" "$@"; }

# prepare <folder>: the folder exists in the guest and `runner` owns it.
prepare() {
  local q
  q="$(printf '%q' "$1")"
  guest "sudo mkdir -p -- $q && sudo chown runner:runner -- $q"
}

# ${syncs[@]+...}: an empty array is an unbound variable to bash 3.2 under set -u.
i=0
for path in ${syncs[@]+"${syncs[@]}"}; do
  mode="${modes[$i]}"
  i=$((i + 1))
  if [ -d "$path" ]; then
    prepare "$path"
    if [ "$mode" = all ]; then
      copy "$path/" "linux-vm:$path/"
    else
      copy --exclude=.git --exclude=.dart_tool "$path/" "linux-vm:$path/"
    fi
  elif [ -f "$path" ]; then
    prepare "$(dirname "$path")"
    copy "$path" "linux-vm:$path"
  else
    echo "::error::linux-vm: --sync $path: no such file or folder" >&2
    exit 1
  fi
done

work="$(pwd)"
prepare "$work"

line="cd $(printf '%q' "$work") &&"
for word in "$@"; do
  line="$line $(printf '%q' "$word")"
done

status=0
# The command runs the package's code, so no line of it is a workflow command.
bash "$here/../../../tool/ci/guest_output.sh" ssh -F "$cfg" linux-vm "$line" || status=$?

# The results are the guest's: read through before anything is written.
copy_back() {
  guest "tar -C $(printf '%q' "$work/test-results") -cf - ." | bash "$here/../../../tool/ci/take_results.sh" "$work"
}
copy_status=0
if guest "test -d $(printf '%q' "$work/test-results")"; then
  copy_back || copy_status=$?
fi
if [ "$copy_status" -ne 0 ]; then
  echo "::error::linux-vm: could not copy test-results/ back from the virtual machine" >&2
  [ "$status" -ne 0 ] || status=1
fi
exit "$status"
