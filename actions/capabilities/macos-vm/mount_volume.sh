#!/usr/bin/env bash
# Mounts a compressed volume on a folder, so that a raw macOS disk of 90 to 140 GB fits
# on a hosted Linux runner.
#
# The volume is a btrfs file system in one sparse file on the runner's disk: it
# compresses everything written to it, keeps holes as holes, and copies a disk image as
# a reference, so the copy each boot of an arm64 system makes takes no room.
#
# Run clear_disk.sh first: the volume may grow to what is free now, less the part kept.
#
# Usage: mount_volume.sh <folder> <GB of the runner's disk to keep free>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -eq 2 ] || { echo "usage: $0 <folder> <GB to keep free>" >&2; exit 2; }
mkdir -p "$1"
folder="$(cd "$1" && pwd)"
if mountpoint -q "$folder"; then
  echo "macos-vm: a volume is already mounted on $folder"
  exit 0  # passes: an earlier step mounted it
fi

bash "$here/../../../tool/ci/apt_install.sh" btrfs-progs
free="$(df --output=avail -B1 / | tail -n 1 | tr -d ' ')"
size=$((free - $2 * 1000000000))
[ "$size" -gt 40000000000 ] || { echo "::error::macos-vm: the disk has $free bytes free, too little for a macOS disk" >&2; exit 1; }
file="/macos-vm-$$.btrfs"
sudo truncate -s "$size" "$file"
sudo mkfs.btrfs -q -m single "$file"
sudo mount -o loop,compress-force=zstd:1,noatime,discard "$file" "$folder"
sudo chown "$(id -u):$(id -g)" "$folder"
df -h / "$folder"
