#!/usr/bin/env bash
# Makes a FAT or exFAT volume for a test run and hands its path on.
#
# The fat-volume capability's logic: action.yml only runs this script. A store
# can live on a USB stick or an SD card; FAT and exFAT have no hard links and
# no permissions, and each system has its own driver for them. This script
# makes an image file, formats it, mounts it writable by the current user on a
# folder of the state folder, and then writes one file there and reads it back.
# Run it on a Linux, macOS or Windows (Git bash) runner, chosen by RUNNER_OS.
#
# In the environment:
#   INPUTS_KIND       fat or exfat; another value exits 1
#   INPUTS_SIZE_MB    size of the image in MB, digits only (default 256)
#   RESULT_FILE           a file that gets the line path=<mounted folder> added
#                         at its end (the action passes GITHUB_OUTPUT)
#   RUNNER_OS             Linux, macOS or Windows
#   RUNNER_TEMP           the state folder is $RUNNER_TEMP/fat-volume
#
# The path is also printed to stdout as path=<mounted folder>. On Windows it is
# the Git bash form of the mount folder. The script never writes GITHUB_ENV or
# GITHUB_PATH.
#
# Linux formats with mkfs.vfat -F 32 (package dosfstools) or mkfs.exfat
# (package exfatprogs), installed through tool/ci/apt_install.sh, and mounts
# through a loop device. On a kernel without exFAT (Ubuntu 20.04's 5.4
# kernel), exfat-fuse and exfat-utils provide the formatter and mount helper.
# macOS uses hdiutil create and attach. Windows runs a
# diskpart script written into the state folder: create vdisk, attach vdisk,
# create partition primary, format, assign mount. diskpart's commands are on
# https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/diskpart
# (create vdisk: https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2012-r2-and-2012/gg252579(v=ws.11),
# assign mount: https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/assign).
#
# Overrides for the offline test (make_volume_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   FAT_VOLUME_STATE      the state folder (default $RUNNER_TEMP/fat-volume)
#   FAT_VOLUME_AS_ROOT    the command that runs a write as root on Linux; set
#                         and empty runs it as the caller (default sudo)
#   FAT_VOLUME_APT_INSTALL        the package install script (default
#                         tool/ci/apt_install.sh)
#
# Usage: INPUTS_KIND=<fat|exfat> RUNNER_OS=<Linux|macOS|Windows> make_volume.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"

kind="${INPUTS_KIND:-}"
size_mb="${INPUTS_SIZE_MB:-256}"
state="${FAT_VOLUME_STATE:-${RUNNER_TEMP:-}/fat-volume}"
as_root="$(as_root FAT_VOLUME)"
apt_install="${FAT_VOLUME_APT_INSTALL:-$CI_ROOT/tool/ci/apt_install.sh}"

case "$kind" in
  fat | exfat) ;;
  *) echo "::error::fat-volume: kind must be fat or exfat, not \"$kind\"" >&2; exit 1 ;;
esac
case "$size_mb" in
  "" | *[!0-9]*) echo "::error::fat-volume: size-mb must be a whole number of MB, not \"$size_mb\"" >&2; exit 1 ;;
esac
case "${RUNNER_OS:-}" in
  Linux | macOS | Windows) ;;
  *) echo "::error::fat-volume: Unsupported OS: ${RUNNER_OS:-}" >&2; exit 1 ;;
esac
if [ "$state" = "/fat-volume" ]; then
  echo "::error::fat-volume: RUNNER_TEMP is not set and no FAT_VOLUME_STATE is given" >&2
  exit 1
fi

mnt="$state/mnt"
rm -rf "$state"
mkdir -p "$state" "$mnt"

make_linux() {
  local mkfs mount_driver=kernel
  if [ "$kind" = fat ]; then
    mkfs=mkfs.vfat
    bash "$apt_install" dosfstools
  else
    if [ "${FAT_VOLUME_NO_EXFAT:-}" = true ] \
      || { ! modprobe -n exfat >/dev/null 2>&1 \
        && ! grep -qw exfat /proc/filesystems 2>/dev/null; }; then
      mkfs=mkfs.exfat
      mount_driver=fuse
      bash "$apt_install" exfat-fuse exfat-utils
    else
      mkfs=mkfs.exfat
      bash "$apt_install" exfatprogs
    fi
  fi
  truncate -s "${size_mb}M" "$state/volume.img"
  if [ "$kind" = fat ]; then
    "$mkfs" -F 32 "$state/volume.img"
  else
    "$mkfs" "$state/volume.img"
  fi
  if [ "$mount_driver" = fuse ]; then
    # The FUSE driver mounts a block device, never an image file, so the image
    # is attached to a loop device first ("fuse: mount failed: Block device
    # required" otherwise).
    local device
    device="$($as_root losetup --find --show "$state/volume.img")"
    $as_root mount.exfat-fuse -o "uid=$(id -u),gid=$(id -g)" "$device" "$mnt"
  else
    $as_root mount -o "loop,uid=$(id -u),gid=$(id -g)" "$state/volume.img" "$mnt"
  fi
  if [ "$kind" = exfat ]; then
    echo "fat-volume: mounted with $mount_driver exFAT driver"
  else
    echo "fat-volume: mounted with kernel FAT driver"
  fi
}

make_macos() {
  local fs="MS-DOS FAT32"
  if [ "$kind" = exfat ]; then fs="ExFAT"; fi
  hdiutil create -size "${size_mb}m" -fs "$fs" -volname WHUPPIVOL "$state/volume.dmg"
  hdiutil attach -nobrowse -mountpoint "$mnt" "$state/volume.dmg"
}

make_windows() {
  local fs=fat32
  if [ "$kind" = exfat ]; then fs=exfat; fi
  local win_state win_mnt
  win_state="$(cygpath -w "$state")"
  win_mnt="$(cygpath -w "$mnt")"
  {
    echo "create vdisk file=\"$win_state\\volume.vhd\" maximum=$size_mb type=expandable"
    echo "attach vdisk"
    echo "create partition primary"
    echo "format fs=$fs quick label=WHUPPIVOL"
    echo "assign mount=\"$win_mnt\""
  } > "$state/diskpart.txt"
  # Git bash rewrites an argument that starts with a slash into a Windows
  # path, so /s would reach diskpart as a folder name ("unable to process the
  # parameters"). The two variables switch that rewriting off for this one
  # command.
  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' diskpart /s "$(cygpath -w "$state/diskpart.txt")"
  mnt="$(cygpath -u "$win_mnt")"
}

case "$RUNNER_OS" in
  Linux)   make_linux ;;
  macOS)   make_macos ;;
  Windows) make_windows ;;
esac

# The volume must take a write and give it back.
check_file="$mnt/whuppi-fat-volume-check"
echo "fat-volume check" > "$check_file" || { echo "::error::fat-volume: cannot write to $mnt" >&2; exit 1; }
if [ "$(cat "$check_file")" != "fat-volume check" ]; then
  echo "::error::fat-volume: a file written to $mnt did not read back" >&2
  exit 1
fi
rm -f "$check_file"

echo "path=$mnt"
write_result path "$mnt"
