#!/usr/bin/env bash
# Fetches Apple's recovery system for macOS 15, and OpenCore and the firmware from
# OSX-KVM at a pinned commit, and makes the empty disk.
#
# The recovery system comes from Apple through OSX-KVM's own script. Into the work
# folder go BaseSystem.img, OpenCore.qcow2, OVMF_CODE.fd, OVMF_VARS.fd and disk.qcow2.
#
# Usage: fetch_recovery.sh <work folder>
set -euo pipefail

commit=4c378a4b5e0b219783683012bec680325eb40719
# guest_install.sh finds the disk by this size, as macOS prints it: 85.9 GB.
disk_size=80G

vm="$(cd "${1:?usage: fetch_recovery.sh <work folder>}" && pwd)"
source_dir="$vm/osx-kvm"
rm -rf "$source_dir"
git init -q "$source_dir"
git -C "$source_dir" fetch -q --depth 1 https://github.com/kholia/OSX-KVM "$commit"
git -C "$source_dir" checkout -q FETCH_HEAD

(cd "$source_dir" && python3 fetch-macOS-v2.py -s sequoia)
dmg="$(find "$source_dir" -name '*.dmg' | sed -n 1p)"
[ -n "$dmg" ] || { echo "::error::macos-vm: the recovery system did not come" >&2; exit 1; }
dmg2img -s -i "$dmg" -o "$vm/BaseSystem.img"
cp "$source_dir/OpenCore/OpenCore.qcow2" "$vm/OpenCore.qcow2"
cp "$source_dir/OVMF_CODE_4M.fd" "$vm/OVMF_CODE.fd"
cp "$source_dir/OVMF_VARS-1920x1080.fd" "$vm/OVMF_VARS.fd"
chmod u+w "$vm/OVMF_VARS.fd" "$vm/OpenCore.qcow2"
qemu-img create -q -f qcow2 "$vm/disk.qcow2" "$disk_size"
rm -rf "${source_dir:?}"
ls -lh "$vm"
