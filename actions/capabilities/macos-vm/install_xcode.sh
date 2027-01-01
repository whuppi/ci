#!/usr/bin/env bash
# Puts Xcodes into the image while its system runs: each archive of a folder becomes
# /Applications/Xcode_<version>.app, with the licence accepted and the first launch done.
#
# The archives are Xcode_<version>.xip, as Apple gives them, or Xcode_<version>.tar.zst,
# a tar of an installed Xcode app (extract_xcode.sh writes one). The newest version is
# the one xcode-select names. A Simulator_<id>.dmg beside them is added as a simulator
# runtime; one the system refuses is a warning.
# With no folder named, the image keeps the Command Line Tools alone.
#
# install_tools.sh runs it, with the user runner able to log in. It is for the x64 image:
# an arm64 system is pulled with its Xcode in it.
#
# Input by environment: MACOS_VM_XCODE_DIR, the folder of archives (may be unset).
#
# Usage: install_xcode.sh <work folder>
: "${MACOS_VM_XCODE_LIMIT:=7200}"   # seconds one Xcode may take
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
export vm
vm="$(cd "${1:?usage: install_xcode.sh <work folder>}" && pwd)"
source "$here/macos_vm_lib.sh"

if [ -z "${MACOS_VM_XCODE_DIR:-}" ]; then
  echo "macos-vm: MACOS_VM_XCODE_DIR is not set, so the image has no Xcode"
  exit 0  # passes: Xcode is optional in an image, and a row that needs it says so itself
fi
[ -d "$MACOS_VM_XCODE_DIR" ] || vm_fail "MACOS_VM_XCODE_DIR is $MACOS_VM_XCODE_DIR, which is no folder"
archives="$(find "$MACOS_VM_XCODE_DIR" -maxdepth 1 -type f \( -name 'Xcode_*.xip' -o -name 'Xcode_*.tar.zst' \) |
  awk '{ v = $0; sub(/.*Xcode_/, "", v); split(v, n, "."); printf "%05d %05d %05d %s\n", n[1], n[2], n[3], $0 }' | sort | cut -d' ' -f4-)"
[ -n "$archives" ] || vm_fail "$MACOS_VM_XCODE_DIR holds no Xcode_<version>.xip and no Xcode_<version>.tar.zst"

send_script() {
  vm_ssh_password 'cat > /tmp/guest_xcode.sh' < "$here/guest_xcode.sh"
}
bounded "$MACOS_VM_TRY_LIMIT" send_script || vm_give_up "the script that unpacks Xcode could not be copied into the guest"

# install_one <archive> <version> <xip|tar>
install_one() {
  if [ "$3" = tar ]; then
    zstd -q -d -c "$1" | vm_ssh_password "bash /tmp/guest_xcode.sh $2 tar"
  else
    vm_ssh_password "bash /tmp/guest_xcode.sh $2 xip" < "$1"
  fi
}
while IFS= read -r archive; do
  name="$(basename "$archive")"
  case "$name" in *.xip) kind=xip ;; *) kind=tar ;; esac
  version="${name#Xcode_}"
  version="${version%.xip}"
  version="${version%.tar.zst}"
  case "$version" in *[!0-9.]* | '') vm_fail "$name names no version of digits and dots" ;; esac
  echo "macos-vm: installing Xcode $version"
  bounded "$MACOS_VM_XCODE_LIMIT" install_one "$archive" "$version" "$kind" || vm_give_up "Xcode $version was not installed"
done <<< "$archives"

# install_runtime <disk image>
install_runtime() {
  vm_ssh_password 'cat > ~/runtime.dmg && xcrun simctl runtime add ~/runtime.dmg; code=$?; rm -f ~/runtime.dmg; exit $code' < "$1"
}
while IFS= read -r runtime; do
  [ -n "$runtime" ] || continue
  echo "macos-vm: adding the simulator runtime $(basename "$runtime")"
  bounded "$MACOS_VM_XCODE_LIMIT" install_runtime "$runtime" ||
    echo "::warning::macos-vm: the runtime was not taken; a row that names its runtime fetches it itself" >&2
done <<< "$(find "$MACOS_VM_XCODE_DIR" -maxdepth 1 -type f -name 'Simulator_*.dmg')"
