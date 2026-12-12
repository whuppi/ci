#!/usr/bin/env bash
# Checks that the FAT volume a machine has takes a file and is the file system asked for.
#
# The check of the fat-volume capability: `make check-fat-volume` runs it, on a
# runner after the capability made the volume (the capability reports its folder,
# and it reaches the target as FAT_VOLUME_PATH), or on a developer's machine that
# has a FAT or exFAT stick mounted. It writes a file to the folder and reads it
# back, then asks the system itself which file system holds the folder and
# fails unless that is the kind asked for.
#
# Env: FAT_VOLUME_PATH, the mounted folder (the capability's result).
#      FAT_KIND, fat or exfat: the kind the volume must be (default fat, the
#      base choice of a row; a row passes the argument only when it asks for
#      another kind).
#
# Overrides for the offline test (check_fat_volume_test.sh); each default is what
# a runner uses, so nothing changes when they are unset:
#   FAT_VOLUME_SYSTEM   linux, macos or windows (default: decided from uname -s;
#                       Git bash on Windows says MINGW or MSYS)
#
# Usage: FAT_VOLUME_PATH=<folder> [FAT_KIND=<fat|exfat>] check_fat_volume.sh
set -euo pipefail

die() {
  echo "::error::fat-volume: $*" >&2
  exit 1
}

volume="${FAT_VOLUME_PATH:-}"
[ -n "$volume" ] || die "FAT_VOLUME_PATH is not set; the fat-volume capability sets it, or name a mounted folder yourself"
[ -d "$volume" ] || die "FAT_VOLUME_PATH is not a folder: $volume"

kind="${FAT_KIND:-fat}"
case "$kind" in
  fat | exfat) ;;
  *) die "FAT_KIND must be fat or exfat, not \"$kind\"" ;;
esac

system="${FAT_VOLUME_SYSTEM:-}"
if [ -z "$system" ]; then
  case "$(uname -s)" in
    Linux) system=linux ;;
    Darwin) system=macos ;;
    MINGW* | MSYS* | CYGWIN*) system=windows ;;
    *) die "unsupported system: $(uname -s)" ;;
  esac
fi

check_file="$volume/whuppi-fat-volume-check"
echo "hello" > "$check_file" || die "cannot write to $volume"
[ "$(cat "$check_file")" = hello ] || die "a file written to $volume did not read back"
rm -f "$check_file"

case "$system" in
  linux)
    fstype="$(findmnt -n -o FSTYPE --target "$volume")"
    # A FUSE mount (exFAT on a kernel before 5.7) says fuseblk: the file
    # system is then the one on the device it mounts.
    if [ "$fstype" = fuseblk ]; then
      # blkid reads the device itself, which only root may on a runner.
      device="$(findmnt -n -o SOURCE --target "$volume")"
      fstype="$(blkid -o value -s TYPE "$device" || true)"
      [ -n "$fstype" ] || fstype="$(sudo -n blkid -o value -s TYPE "$device" || true)"
    fi
    df -T "$volume" ;;
  macos)
    info="$(diskutil info "$volume")"
    echo "$info"
    fstype="$(printf '%s\n' "$info" | awk -F: '/File System Personality/ {gsub(/^[ \t]+/, "", $2); print $2}')" ;;
  windows)
    # PowerShell names the volume that holds a path, which works for a volume
    # mounted on a folder. The folder's mount is printed first, so a wrong
    # answer can be read from the log.
    win="$(cygpath -w "$volume")"
    MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' mountvol "$win" /L || true
    fstype="$(WIN="$win" powershell -NoProfile -NonInteractive -Command "(Get-Volume -FilePath \$env:WIN).FileSystemType" | tr -d '\r')" ;;
  *) die "unknown system \"$system\"" ;;
esac

echo "file system: $fstype"
if [ "$kind" = fat ]; then want='vfat|MS-DOS FAT32|FAT32'; else want='exfat|ExFAT'; fi
if ! grep -Eix "($want)" <<< "$fstype" > /dev/null; then
  die "expected $kind, the system reports ${fstype:-nothing}"
fi
