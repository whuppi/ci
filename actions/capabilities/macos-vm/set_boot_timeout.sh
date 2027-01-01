#!/usr/bin/env bash
# Makes OpenCore's boot menu start its default entry by itself after 20 seconds.
#
# It mounts the OpenCore image through the nbd kernel module and changes one value of
# its config.plist. The 20 seconds are also the time vm_recovery has to pick the
# recovery system instead.
#
# Usage: set_boot_timeout.sh <OpenCore.qcow2>
set -euo pipefail

file="${1:?usage: set_boot_timeout.sh <OpenCore.qcow2>}"
nbd=/dev/nbd0
mount_dir="$(mktemp -d)"

clean_up() {
  sudo umount "$mount_dir" 2>/dev/null || true
  sudo qemu-nbd -d "$nbd" > /dev/null || true
  rmdir "$mount_dir" 2>/dev/null || true
}
trap clean_up EXIT

sudo modprobe nbd max_part=8
sudo qemu-nbd -f qcow2 -c "$nbd" "$file"
sleep 3
sudo mount "${nbd}p1" "$mount_dir"
sudo python3 - "$mount_dir/EFI/OC/config.plist" <<'PYTHON'
import plistlib
import sys

path = sys.argv[1]
with open(path, "rb") as source:
    config = plistlib.load(source)
print("macos-vm: the boot menu's timeout was", config["Misc"]["Boot"]["Timeout"])
config["Misc"]["Boot"]["Timeout"] = 20
with open(path, "wb") as target:
    plistlib.dump(config, target)
PYTHON
sudo umount "$mount_dir"
