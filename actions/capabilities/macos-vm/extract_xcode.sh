#!/usr/bin/env bash
# Takes Xcode out of Cirrus Labs' public macOS image, on a hosted Linux runner, and
# writes it as the archive install_xcode.sh reads.
#
# The image's raw disk is pulled by its pinned digest (pull_tart_image.sh) onto a
# compressed volume (mount_volume.sh). Its APFS data volume is mounted read only with
# the kernel module linux-apfs-rw, built from a pinned commit: it reads every
# compression macOS uses, which apfs-fuse does not. The Xcode of the tag's version goes
# to <output folder>/Xcode_<version>.tar.zst, with its links and modes. The module names
# extended attributes `osx.<name>`, and the tar keeps them under that name.
#
# The iOS simulator runtimes the image holds as disk images are copied too, as
# Simulator_<id>.dmg. When none is found the line says so: a row that names its runtime
# has the ios-simulator capability fetch it.
#
# Usage: extract_xcode.sh <work folder> <output folder> [<name>:<tag>]
#   the image is macos-sequoia-xcode:16.4 when none is named
set -euo pipefail

apfs_commit=84d02be3d0d9cbbd38cbd1b71866dd275c1427a4

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -ge 2 ] || { echo "usage: $0 <work folder> <output folder> [<name>:<tag>]" >&2; exit 2; }
image="${3:-macos-sequoia-xcode:16.4}"
version="${image##*:}"
mkdir -p "$1" "$2"
work="$(cd "$1" && pwd)"
out="$(cd "$2" && pwd)"
source "$here/macos_vm_lib.sh"

if [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ]; then bash "$here/clear_disk.sh" --keep-tools; fi
bash "$here/../../../tool/ci/apt_install.sh" build-essential kmod zstd "linux-headers-$(uname -r)"

echo "macos-vm: building the APFS module"
git init -q "$work/apfs"
git -C "$work/apfs" fetch -q --depth 1 https://github.com/linux-apfs/linux-apfs-rw "$apfs_commit"
git -C "$work/apfs" checkout -q FETCH_HEAD
make -C "$work/apfs"
# Newer kernels have this inside; the older ones load it.
sudo modprobe libcrc32c 2>/dev/null || true
sudo insmod "$work/apfs/apfs.ko"

# The archives are written outside the volume, so 30 GB stay free for them.
bash "$here/mount_volume.sh" "$work/volume" 30
bash "$here/pull_tart_image.sh" "$image" "$work/volume/system"

loop=""
data="$work/data"
mkdir -p "$data"
clean_up() {
  sudo umount "$data" 2>/dev/null || true
  if [ -n "$loop" ]; then sudo losetup -d "$loop" || true; fi
}
trap clean_up EXIT
loop="$(sudo losetup --find --show --read-only --partscan "$work/volume/system/disk.img")"
sudo udevadm settle
lsblk "$loop"

# The number of the data volume is not fixed, so each volume of each partition is
# looked at; the data volume is the one that holds an Xcode.
found=""
for part in "$loop"p*; do
  for number in 0 1 2 3 4 5 6 7; do
    sudo mount -t apfs -o "ro,vol=$number" "$part" "$data" 2>/dev/null || continue
    if sudo find "$data/Applications" -maxdepth 1 -type d -name 'Xcode*.app' 2>/dev/null | grep . > /dev/null; then
      found="$part, volume $number"
      break 2
    fi
    sudo umount "$data"
  done
done
[ -n "$found" ] || { sudo dmesg | grep -i apfs | tail -n 20 >&2 || true; vm_fail "no volume of $image holds an Xcode that could be read"; }
echo "macos-vm: Xcode is on $found"

app=""
while IFS= read -r candidate; do
  has="$(sudo python3 -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb"))["CFBundleShortVersionString"])' "$candidate/Contents/Info.plist")"
  echo "macos-vm: ${candidate##*/} is Xcode $has"
  if [ "$has" = "$version" ]; then app="${candidate##*/}"; fi
done < <(sudo find "$data/Applications" -maxdepth 1 -type d -name 'Xcode*.app')
[ -n "$app" ] || vm_fail "$image holds no Xcode $version"

echo "macos-vm: writing Xcode_$version.tar.zst"
sudo tar --xattrs --xattrs-include='*' -C "$data/Applications" -cf - "$app" | zstd -q -T0 -10 -o "$out/Xcode_$version.tar.zst.part"
mv "$out/Xcode_$version.tar.zst.part" "$out/Xcode_$version.tar.zst"

runtimes=0
while IFS= read -r runtime; do
  copy="$out/Simulator_$(basename "$runtime")"
  sudo cp "$runtime" "$copy"
  sudo chown "$(id -u):$(id -g)" "$copy"
  runtimes=$((runtimes + 1))
done < <(sudo find "$data/Library/Developer/CoreSimulator/Images" -maxdepth 1 -type f -name '*.dmg' 2>/dev/null)
[ "$runtimes" -gt 0 ] || echo "::warning::macos-vm: $image holds no simulator runtime that could be read"
ls -lh "$out"
