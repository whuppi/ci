#!/usr/bin/env bash
# shellcheck shell=bash
# ────────────────────────────────────────────────────────────────────
# lock.sh — fetch the makers' tables by pin and write a package's support lock.
#
# A package runs it through tool/ci_tool.sh at the release its workflows pin
# (docs/ARCHITECTURE.md). Edit it here, in whuppi/ci: a package holds no copy of it.
#
# Run it from the package's root. It reads the pins from the package's
# tool/versions.env (the environment wins), downloads through whuppi/ci's own
# fetch_verified.sh into a fresh folder that is removed on exit, and runs
#
#   bash tool/support_matrix/support.sh lock [--flutter FILE --flutter-ref REF] [--bcd FILE]
#
# with every argument of its own added at the end (so `--model PATH` works).
# The exit code is the tool's.
#
# Pins:
#   FLUTTER_PLATFORMS_REF      a full commit id of flutter/website; without it
#                              no Flutter file is fetched, and the tool refuses a
#                              model with a flutter: range
#   FLUTTER_PLATFORMS_SHA256   the sha256 of that commit's
#                              sites/docs/src/content/reference/supported-platforms.md
#   MDN_BCD_VERSION            the version of the npm package
#                              @mdn/browser-compat-data; when set, its tarball
#                              is fetched and package/data.json is passed as --bcd
#   MDN_BCD_SHA256             the sha256 of that tarball
#   BIONIC_REF                a full commit id of platform/bionic; with it the six
#                             bionic files are fetched at that commit (libc, libm
#                             and libdl: the map file and Android.bp of each), and
#                             each sha256 is that of the base64 text the server sends:
#                             BIONIC_LIBC_MAP_SHA256, BIONIC_LIBM_MAP_SHA256,
#                             BIONIC_LIBDL_MAP_SHA256, BIONIC_LIBC_BP_SHA256,
#                             BIONIC_LIBM_BP_SHA256, BIONIC_LIBDL_BP_SHA256
#   GLIBC_REF                 a glibc release tag (glibc-2.41); with it the two
#                             abilist files are fetched, and their sha256 is of the
#                             raw bytes: GLIBC_X86_64_SHA256, GLIBC_AARCH64_SHA256
#   A computed system's floor is read from these files, so the tool gets them as
#   --system DIR; a package with no pin passes none.
#
# Env:
#   DART   the SDK command, one or more words (default dart)
#
# Env, for the package's own pins and the offline test (lock_test.sh); the default
# is what a package uses:
#   SUPPORT_LOCK_PINS    the pins file (default tool/versions.env of the folder run in)
#   SUPPORT_LOCK_FETCH   the download script (default: whuppi/ci's tool/fetch_verified.sh)
#
# Exit: 2 when FLUTTER_PLATFORMS_REF is set and not 40 hex characters, or is
# missing for a model with a flutter: range (the tool says so).
# ────────────────────────────────────────────────────────────────────
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../pins.sh
. "$here/../pins.sh"
pins="${SUPPORT_LOCK_PINS:-$PWD/tool/versions.env}"
if [ -f "$pins" ]; then
  load_pins "$pins"
fi

fetch="${SUPPORT_LOCK_FETCH:-$here/../fetch_verified.sh}"

ref="${FLUTTER_PLATFORMS_REF:-}"
if [ -n "$ref" ] && ! [[ "$ref" =~ ^[0-9a-f]{40}$ ]]; then
  echo "lock: FLUTTER_PLATFORMS_REF is not a full commit id (40 hex characters): $ref" >&2
  exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT

flutter=()
if [ -n "$ref" ]; then
  bash "$fetch" \
    "https://raw.githubusercontent.com/flutter/website/$ref/sites/docs/src/content/reference/supported-platforms.md" \
    "${FLUTTER_PLATFORMS_SHA256:-}" "$work/supported-platforms.md"
  flutter=(--flutter "$work/supported-platforms.md" --flutter-ref "$ref")
fi

bcd=()
if [ -n "${MDN_BCD_VERSION:-}" ]; then
  bash "$fetch" \
    "https://registry.npmjs.org/@mdn/browser-compat-data/-/browser-compat-data-$MDN_BCD_VERSION.tgz" \
    "${MDN_BCD_SHA256:-}" "$work/bcd.tgz"
  mkdir "$work/bcd"
  tar -xzf "$work/bcd.tgz" -C "$work/bcd" package/data.json
  bcd=(--bcd "$work/bcd/package/data.json")
fi

# The vendor files a computed system reads (android's floor from bionic's map
# files, linux's from glibc's abilist files), fetched only when the package pins
# them: a package with no native symbol needs no pin.
system=()
if [ -n "${BIONIC_REF:-}${GLIBC_REF:-}" ]; then
  mkdir -p "$work/system/bionic" "$work/system/glibc"
  system=(--system "$work/system")
fi
# fetch_text <url> <sha256> <dest>: a googlesource file is pinned as the base64
# text the server sends, then decoded to dest.
fetch_text() {
  bash "$fetch" "$1" "$2" "$3.b64"
  base64 -d < "$3.b64" > "$3"
  rm -f "$3.b64"
}
if [ -n "${BIONIC_REF:-}" ]; then
  bionic="https://android.googlesource.com/platform/bionic/+/$BIONIC_REF"
  fetch_text "$bionic/libc/libc.map.txt?format=TEXT" "${BIONIC_LIBC_MAP_SHA256:-}" "$work/system/bionic/libc.map.txt"
  fetch_text "$bionic/libm/libm.map.txt?format=TEXT" "${BIONIC_LIBM_MAP_SHA256:-}" "$work/system/bionic/libm.map.txt"
  fetch_text "$bionic/libdl/libdl.map.txt?format=TEXT" "${BIONIC_LIBDL_MAP_SHA256:-}" "$work/system/bionic/libdl.map.txt"
  fetch_text "$bionic/libc/Android.bp?format=TEXT" "${BIONIC_LIBC_BP_SHA256:-}" "$work/system/bionic/libc.bp"
  fetch_text "$bionic/libm/Android.bp?format=TEXT" "${BIONIC_LIBM_BP_SHA256:-}" "$work/system/bionic/libm.bp"
  fetch_text "$bionic/libdl/Android.bp?format=TEXT" "${BIONIC_LIBDL_BP_SHA256:-}" "$work/system/bionic/libdl.bp"
fi
if [ -n "${GLIBC_REF:-}" ]; then
  glibc="https://sourceware.org/git/?p=glibc.git;a=blob_plain;hb=refs/tags/$GLIBC_REF"
  bash "$fetch" "$glibc;f=sysdeps/unix/sysv/linux/x86_64/64/libc.abilist" \
    "${GLIBC_X86_64_SHA256:-}" "$work/system/glibc/x86_64.abilist"
  bash "$fetch" "$glibc;f=sysdeps/unix/sysv/linux/aarch64/libc.abilist" \
    "${GLIBC_AARCH64_SHA256:-}" "$work/system/glibc/aarch64.abilist"
fi

status=0
bash "$here/support.sh" lock \
  ${flutter[@]+"${flutter[@]}"} ${bcd[@]+"${bcd[@]}"} ${system[@]+"${system[@]}"} "$@" || status=$?
exit "$status"
