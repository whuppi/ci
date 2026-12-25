#!/usr/bin/env bash
# Refuses a row that asks for the machine and for something that cannot work
# inside it. Run by actions/row-setup before any capability.
#
# Input by environment: RUNNER_OS and RUNNER_ARCH (the runner's own), and one
# variable per switch key, named ROW_ and the key in upper case with _ for -
# (ROW_CHROME, ROW_RUST, ROW_ANDROID_EMULATOR and so on). A key counts as set
# when its value is anything but empty or false. A value key (rust-targets,
# artifact-cache-make and the like) is read through its switch, so setup passes no
# variable for it. Exit 1, naming every refused key that is set in one message,
# or when the runner is not Linux X64. A key that works in the machine and is
# set is named in a notice.
#
# Every read key of tool/row_keys.txt is in exactly one of the two lists below
# (tool/ci/lint_actions.sh checks it).
#
# Works in the machine:
#   make, args, timeout_minutes, hung, unread, linux-vm, linux-packages   the target, its arguments, its limit, what names a hang, the machine
#   free-disk-space, cache-save, cache-backend   host steps, unchanged by the machine
#   fvm               `true` (the default) only: the machine is given the SDK
#                     cache the host's fvm capability made
#   fvm-floor         the host's fvm capability installs the floor SDK into
#                     the SDK cache, which run_row_in_vm.sh copies into the
#                     guest at the same path, so FVM_FLOOR_DART and
#                     FVM_FLOOR_FLUTTER name programs there as on the host
#   rust              linux-vm/guest_setup.sh installs the caller's pinned
#                     rustup toolchain in the guest; cargo caches are ignored
#   chrome, firefox   linux-vm/guest_setup.sh runs install_chrome.sh and
#                     install_firefox.sh in the guest, and no host step runs for
#                     them. Both download through fetch_verified.sh and need
#                     only curl, unzip, xz-utils, tar and sudo, which the guest
#                     has. The builds run on Ubuntu 20.04: Google lists 64-bit
#                     Ubuntu 18.04+ for Chrome
#                     (support.google.com/chrome/a/answer/7100626); Mozilla
#                     lists glibc 2.17, GTK+ 3.14, libglib 2.42 and libstdc++
#                     4.8.1 for Firefox 162
#                     (mozilla.org/en-US/firefox/162.0/system-requirements),
#                     and the guest has glibc 2.31. The libraries a browser
#                     loads are not in the guest's base set: the row names them
#                     in linux-packages (libasound2 is the 20.04 name, 24.04
#                     calls it libasound2t64).
#   headless-display  guest_setup.sh installs xvfb through tool/ci/apt_install.sh
#                     and run_row_in_vm.sh puts xvfb-run in front of the run
#                     script, as actions/row-run/direct.sh does on the host.
#   fat-volume        make_volume.sh needs mkfs.vfat (dosfstools, installed by
#                     the script), a loop device and sudo mount, all in the
#                     guest; exFAT uses the kernel driver when present and the
#                     Ubuntu 20.04 FUSE driver otherwise.
set -euo pipefail

works=""
for key in make args timeout_minutes hung unread linux-vm linux-packages free-disk-space cache-save cache-backend ios-simulator-model fvm fvm-floor rust rust-vendor-paths rust-vendor-root rust-engine-glob rust-target-dir-file rust-targets rust-cache rust-cache-key rust-engine-key rust-ghcr-target rust-cache-save chrome firefox headless-display fat-volume; do
  var="ROW_$(printf '%s' "$key" | tr 'a-z-' 'A-Z_')"
  case "${!var:-}" in
    "" | false) ;;
    *) works="$works $key" ;;
  esac
done

# Refused, because:
#   java              its capability is the third-party setup-java action, which
#                     has no script to run in the guest; a row names a JDK
#                     package in linux-packages instead
#   safari, ios-simulator   macOS only
#   hw-accel, android-emulator and its value keys android-emulator-image,
#                     android-emulator-firefox and android-emulator-reconcile, api-level, report-json   the guest is a virtual
#                     machine on the runner's own /dev/kvm, and no page offers a
#                     second level of KVM inside it, so an emulator there would
#                     run without acceleration
#   rust-cache and its value keys   cargo caches are host steps and are ignored
#                     in the machine; the rust toolchain itself runs in guest
#   artifact-cache and its value keys   the artifact is built and cached on the host,
#                     against the host's C library; build it in the guest with
#                     rust instead
#   gradle-cache, xcode-cache, pods-cache, registry-cache and their value keys,
#                     and stage-key   the restore and the save run on the host;
#                     the guest's files never reach the save step
#   A value key whose default is not empty or false (android-emulator-reconcile,
#   rust-cache, cache-save of a refused capability) is not handed to this
#   script: its capability's own key is the one that is refused.
bad=""
for key in java safari hw-accel android-emulator android-emulator-image android-emulator-firefox android-emulator-reconcile api-level report-json ios-simulator ios-simulator-runtime artifact-cache artifact-cache-name artifact-cache-paths artifact-cache-ready-files artifact-cache-key-paths artifact-cache-key-files artifact-cache-make artifact-cache-save gradle-cache xcode-cache xcode-cache-target xcode-key-extra pods-cache pods-cache-target pods-cache-fresh stage-key registry-cache registry-cache-path registry-cache-fresh registry-cache-missing; do
  var="ROW_$(printf '%s' "$key" | tr 'a-z-' 'A-Z_')"
  case "${!var:-}" in
    "" | false) ;;
    *) bad="$bad $key" ;;
  esac
done

if [ "${ROW_FVM:-}" = false ]; then
  echo "::error::linux-vm: a row with fvm: false does not run inside the machine yet: run_row_in_vm.sh needs the SDK cache that the fvm capability makes" >&2
  exit 1
fi

if [ "${RUNNER_OS:-}" != Linux ] || [ "${RUNNER_ARCH:-}" != X64 ]; then
  echo "::error::linux-vm: the machine runs on a Linux X64 runner only, this one is ${RUNNER_OS:-unknown} ${RUNNER_ARCH:-unknown}" >&2
  exit 1
fi

if [ -n "$bad" ]; then
  echo "::error::linux-vm: these keys do not work inside the machine yet:$bad" >&2
  exit 1
fi
if [ -n "$works" ]; then
  echo "linux-vm: these keys run inside the machine:$works"
fi
