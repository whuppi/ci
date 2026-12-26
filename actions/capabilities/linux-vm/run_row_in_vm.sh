#!/usr/bin/env bash
# Runs a row's make target inside the virtual machine boot_vm.sh started, with the
# same script and arguments as on the host. Nothing is installed twice: the SDK
# the host's fvm capability installed is copied into the guest at the same
# paths. In order: the guest's packages, then one run_in_vm.sh call that copies
# the files in and runs the command; its exit code is this script's, and
# test-results/ comes back through run_in_vm.sh.
#
# When the row asks for a capability that runs in the guest (the keys of
# guest_setup.sh --list: a browser, a display, a FAT volume), the repository's
# own folder is copied in too, and the one call splits in two: the first
# copies the files in and runs guest_setup.sh, the second runs the command with
# the env file that guest_setup.sh wrote sourced first, and under xvfb-run when
# the row asks for headless-display. A guest_setup.sh that fails ends this
# script with its exit code before the command starts. A row that asks for none
# of them makes the one call it always made. Every row also gets the action's ci
# tree at its own path, and CI_TOOL_ROOT names that path in the guest.
#
# Input by environment:
#   LINUX_VM_DIR    the state folder of the machine (run_in_vm.sh's own default
#                   when empty)
#   ROW_LINUX_PACKAGES  the row's linux-packages, separated by spaces, may be empty;
#                   each word must match ^[a-z0-9][a-z0-9.+-]*$
#   RUN_SCRIPT      the script actions/row-run composed (default /tmp/make-run.sh)
#   ARGS_FILE       the make-args file actions/row-run wrote (required)
#   INPUTS_ENV_FILE        the env file of actions/row-setup, may be empty
#   ROW_TIMEOUT     the row's timeout in minutes; the command runs under the row's
#                   time limit (actions/row-run/row_limit.sh), which needs INPUTS_ENV_FILE
#   FVM_DIR         the folder of the fvm program (default /opt/fvm)
#   FVM_CACHE_PATH  the folder of the SDK cache (required); copied, and the
#                   command sees the same path
#   PUB_CACHE       the host's pub cache (default $HOME/.pub-cache); copied when
#                   it exists, and the command sees the same path
#   ROW_<KEY>       the row's value of each key guest_setup.sh --list names (the
#                   key in upper case, _ for -); empty or false means not asked
#   LINUX_VM_GUEST_DIR  the guest's state folder for guest_setup.sh (default
#                   /tmp/linux-vm-guest)
#   LINUX_VM_RUN    the program that runs a command in the machine (default
#                   run_in_vm.sh beside this script); tests put a stub here
#
# Usage: run_row_in_vm.sh <make target>
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
target="${1:?usage: run_row_in_vm.sh <make target>}"
row_limit="$here/../../row-run/row_limit.sh"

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

# The capabilities of the row that run in the guest: the keys guest_setup.sh
# lists, each asked when its ROW_ variable is anything but empty or false.
ci_root="$(cd "$here/../../.." && pwd)"
asked=()
# The guest is synced from the action's own ci tree at its own path, so the
# tools a row runs are the bytes of the action that started it, and CI_TOOL_ROOT
# is that same path inside the guest.
guest_env=()
while IFS= read -r key; do
  var="ROW_$(printf '%s' "$key" | tr 'a-z-' 'A-Z_')"
  case "${!var:-}" in
    "" | false) ;;
    *) asked+=("$key"); guest_env+=("$var=${!var}") ;;
  esac
done < <(bash "$here/guest_setup.sh" --list)

syncs=(--sync-all "$(pwd)" --sync-all "$fvm_dir" --sync-all "$fvm_cache")
if [ -d "$pub_cache" ]; then syncs+=(--sync-all "$pub_cache"); fi
syncs+=(--sync-all "$ci_root")
syncs+=(--sync "$run_script" --sync "$args_file")
if [ -n "$env_file" ]; then syncs+=(--sync "$env_file"); fi

guest_path="PATH=$fvm_dir:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

if [ "${#asked[@]}" -eq 0 ]; then
  ROW_MAKE="$target" bash "$row_limit" bash "$vm_run" "${syncs[@]}" -- env \
    "$guest_path" \
    "FVM_CACHE_PATH=$fvm_cache" "PUB_CACHE=$pub_cache" "CI_TOOL_ROOT=$ci_root" CI=true GITHUB_ACTIONS=true \
    bash "$run_script" "$target"
  exit 0  # passes: the guest ran the row; its failure ends the script above
fi

guest_dir="${LINUX_VM_GUEST_DIR:-/tmp/linux-vm-guest}"
bash "$vm_run" "${syncs[@]}" -- env "$guest_path" "LINUX_VM_GUEST_DIR=$guest_dir" "${guest_env[@]}" \
  bash "$ci_root/actions/capabilities/linux-vm/guest_setup.sh" "${asked[@]}"

# The display prefix goes first, as in actions/row-run/direct.sh; the shell sources
# the env file and then becomes the run script.
display=()
case " ${asked[*]} " in *" headless-display "*) display=(xvfb-run) ;; esac
ROW_MAKE="$target" bash "$row_limit" bash "$vm_run" -- env \
  "$guest_path" \
  "FVM_CACHE_PATH=$fvm_cache" "PUB_CACHE=$pub_cache" "CI_TOOL_ROOT=$ci_root" CI=true GITHUB_ACTIONS=true \
  ${display[@]+"${display[@]}"} bash -c '. "$0"; exec bash "$@"' "$guest_dir/env.sh" "$run_script" "$target"
