#!/usr/bin/env bash
# Gets the two halves of the arm64 machine side by side: the macOS system, straight from
# Cirrus Labs' registry, and the emulator that runs it.
#
# The system is our own copy of the Cirrus Labs image when tool/versions.env pins one,
# MACOS_VM_ARM64_IMAGE, and MACOS_VM_ARM64_IMAGE_SOURCE, the digest it was made from, is
# the digest pinned for MACOS_VM_SYSTEM; otherwise that image is pulled from Cirrus Labs.
# A pinned copy that cannot be fetched is an error, never a reason to pull. Fetching it
# needs MACOS_VM_IMAGE_KEY.
#
# Our other archive holds the emulator, Rootstock and the firmware. With INPUTS_IMAGE
# empty the archive is the one tool/versions.env pins as
# MACOS_VM_ARM64_EMULATOR; when it pins none, the emulator is built here, which takes about
# 20 minutes on a hosted runner. An archive that is named and cannot be
# fetched is an error, never a reason to build.
#
# The emulator reads a raw disk only. An image whose config says diskFormat asif, Apple's
# sparse format, is converted first (asif_to_raw.py). On the compressed volume of
# mount_volume.sh the raw disk shares its blocks with the image, so both together take
# the room of one; on another file system the conversion needs the room of the written
# part twice. The ASIF image is deleted as soon as the raw disk is checked. A format that
# is neither raw nor asif, or a disk with no partition table, is an error.
#
# Input by environment:
#   MACOS_VM_SYSTEM       the system (default macos-golden-gate-xcode:27.2, with Xcode in
#                         it; macos-golden-gate-vanilla:27.2 is macOS alone)
#   MACOS_VM_SYSTEM_DIR   the folder it goes to (required)
#   MACOS_VM_IMAGE_DIR    the folder the emulator goes to (required)
#   INPUTS_IMAGE          the emulator's archive, as fetch_image.sh takes it, or empty
# Override for the offline test: MACOS_VM_PINS, the file that pins our archives (default
# tool/versions.env).
#
# Usage: prepare_arm64.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
system="${MACOS_VM_SYSTEM:-macos-golden-gate-xcode:27.2}"
system_dir="${MACOS_VM_SYSTEM_DIR:?prepare_arm64.sh: MACOS_VM_SYSTEM_DIR is not set}"
image_dir="${MACOS_VM_IMAGE_DIR:?prepare_arm64.sh: MACOS_VM_IMAGE_DIR is not set}"
pins="${MACOS_VM_PINS:-$here/../../../tool/versions.env}"

# pinned <name> <file>: prints the value the file pins for the name, or nothing.
pinned() {
  sed -n "s/^$1=\"\(.*\)\"\$/\1/p" "$2"
}

own="$(pinned MACOS_VM_ARM64_IMAGE "$pins")"
if [ -n "$own" ]; then
  of="CIRRUS_$(printf '%s' "$system" | tr 'a-z' 'A-Z' | tr -c 'A-Z0-9' '_')_DIGEST"
  wanted="$(pinned "$of" "$here/../../../tool/versions.env")"
  if [ -z "$wanted" ] || [ "$(pinned MACOS_VM_ARM64_IMAGE_SOURCE "$pins")" != "$wanted" ]; then
    echo "macos-vm: our copy is not made from $system as pinned, so it is pulled from Cirrus Labs"
    own=""
  fi
fi
if [ -n "$own" ]; then
  # Two fetches run side by side below, and one of them must not install oras under the other.
  source "$here/registry_lib.sh"
  get_oras "$own"
fi

pull_system() {
  local format disk="$system_dir/disk.img"
  if [ -n "$own" ]; then
    INPUTS_IMAGE="$own" INPUTS_ARCH=arm64-system MACOS_VM_IMAGE_DIR="$system_dir" bash "$here/fetch_image.sh" || return 1
    python3 "$here/asif_to_raw.py" --check "$disk" || return 1
    return 0  # passes: our copy holds the raw disk, and it has its partition table
  fi
  bash "$here/pull_tart_image.sh" "$system" "$system_dir"
  format="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("diskFormat", "raw"))' "$system_dir/config.json")"
  case "$format" in
    raw) ;;
    asif)
      # A folder of an earlier run holds the raw disk already.
      if [ "$(head -c 4 "$disk" | tr -d '\0')" = shdw ]; then
        python3 "$here/asif_to_raw.py" "$disk" "$system_dir/disk.raw"
        mv "$system_dir/disk.raw" "$disk"
      fi ;;
    *)
      echo "::error::macos-vm: the disk of $system has the format '$format'; the emulator reads raw, and asif can be converted" >&2
      return 1 ;;
  esac
  python3 "$here/asif_to_raw.py" --check "$disk"
}

pull_system &
pull=$!
trap 'kill "$pull" 2>/dev/null || true' EXIT

archive="${INPUTS_IMAGE:-}"
if [ -z "$archive" ]; then
  archive="$(pinned MACOS_VM_ARM64_EMULATOR "$pins")"
fi
if [ -n "$archive" ]; then
  INPUTS_IMAGE="$archive" INPUTS_ARCH=arm64 bash "$here/fetch_image.sh"
else
  echo "macos-vm: no archive of the emulator is named or pinned, so it is built here (about 20 minutes)"
  bash "$here/build_arm64_emulator.sh" "$image_dir.build" "$image_dir"
  rm -rf "${image_dir:?}.build"
fi
wait "$pull" || { echo "::error::macos-vm: $system could not be pulled or made ready; the lines above say why" >&2; exit 1; }
trap - EXIT
