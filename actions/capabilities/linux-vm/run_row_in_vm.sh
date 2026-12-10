#!/usr/bin/env bash
# Runs a row's make target inside the virtual machine boot_vm.sh started, with the
# same script and arguments as on the host. Nothing is installed twice: the SDK
# the host's fvm capability installed is copied into the guest at the same
# paths. In order: the guest's packages, then one run_in_vm.sh call that copies
# the files in and runs the command; its exit code is this script's, and
# test-results/ comes back through run_in_vm.sh.
#
# Input by environment:
#   LINUX_VM_DIR    the state folder of the machine (run_in_vm.sh's own default
#                   when empty)
#   ROW_LINUX_PACKAGES  the row's linux-packages, separated by spaces, may be empty;
#                   each word must match ^[a-z0-9][a-z0-9.+-]*$
#   RUN_SCRIPT      the script actions/run composed (default /tmp/make-run.sh)
#   ARGS_FILE       the make-args file actions/run wrote (required)
#   INPUTS_ENV_FILE        the env file of actions/setup, may be empty
#   FVM_DIR         the folder of the fvm program (default /opt/fvm)
#   FVM_CACHE_PATH  the folder of the SDK cache (required); copied, and the
#                   command sees the same path
#   PUB_CACHE       the host's pub cache (default $HOME/.pub-cache); copied when
#                   it exists, and the command sees the same path
#   LINUX_VM_RUN    the program that runs a command in the machine (default
#                   run_in_vm.sh beside this script); tests put a stub here
#
# Usage: run_row_in_vm.sh <make target>
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
target="${1:?usage: run_row_in_vm.sh <make target>}"

vm_run="${LINUX_VM_RUN:-$here/run_in_vm.sh}"
packages="${ROW_LINUX_PACKAGES:-}"
run_script="${RUN_SCRIPT:-/tmp/make-run.sh}"
args_file="${ARGS_FILE:?run_row_in_vm.sh: ARGS_FILE is not set}"
env_file="${INPUTS_ENV_FILE:-}"
fvm_dir="${FVM_DIR:-/opt/fvm}"
fvm_cache="${FVM_CACHE_PATH:?run_row_in_vm.sh: FVM_CACHE_PATH is not set}"
pub_cache="${PUB_CACHE:-$HOME/.pub-cache}"

# Every word is checked before anything runs. Globbing is off so that a word
# such as * is refused as a word, never expanded to file names.
words=()
set -f
for word in $packages; do
  case "$word" in
    [a-z0-9]*) ;;
    *) echo "::error::linux-vm: linux-packages: \"$word\" is not a package name" >&2; exit 1 ;;
  esac
  case "$word" in
    *[!a-z0-9.+-]*) echo "::error::linux-vm: linux-packages: \"$word\" is not a package name" >&2; exit 1 ;;
  esac
  words+=("$word")
done
set +f

bash "$vm_run" -- sudo apt-get update
bash "$vm_run" -- sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  make git unzip xz-utils curl ca-certificates ${words[@]+"${words[@]}"}

syncs=(--sync-all "$(pwd)" --sync-all "$fvm_dir" --sync-all "$fvm_cache")
if [ -d "$pub_cache" ]; then syncs+=(--sync-all "$pub_cache"); fi
syncs+=(--sync "$run_script" --sync "$args_file")
if [ -n "$env_file" ]; then syncs+=(--sync "$env_file"); fi

exec bash "$vm_run" "${syncs[@]}" -- env \
  "PATH=$fvm_dir:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
  "FVM_CACHE_PATH=$fvm_cache" "PUB_CACHE=$pub_cache" CI=true GITHUB_ACTIONS=true \
  bash "$run_script" "$target"
