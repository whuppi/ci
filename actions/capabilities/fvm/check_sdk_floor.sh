#!/usr/bin/env bash
# Proves, on a machine where the fvm capability ran for a row with fvm-floor:
# true, that the floor SDK is installed beside the pinned one:
# `$FVM_FLOOR_DART --version` and `fvm dart --version` both print a Dart
# version, and the two differ.
#
# FVM_FLOOR_DART is the floor's dart, which the capability names in its result
# and actions/row-setup exports to the make target; the check fails when it is
# empty. `fvm dart` runs in the package folder, the parent of the folder of the
# package's pin file (SDK_FLOOR_PINS, default $PWD/tool/versions.env), where
# .fvmrc names the pinned SDK.
#
# Usage: FVM_FLOOR_DART=<path of the floor's dart> [SDK_FLOOR_PINS=<pin file>] check_sdk_floor.sh
set -euo pipefail

die() {
  echo "::error::sdk-floor: $*" >&2
  exit 1
}

floor_dart="${FVM_FLOOR_DART:-}"
[ -n "$floor_dart" ] || die "FVM_FLOOR_DART is empty; the row asks for fvm-floor, and the fvm capability names the floor's dart"

pins="${SDK_FLOOR_PINS:-$PWD/tool/versions.env}"
[ -f "$pins" ] || die "the pin file $pins cannot be read"
cd "$(dirname "$pins")/.."

version_of() {
  local out
  out=$("$@" 2>&1) || die "$* failed: $out"
  grep -oE 'Dart SDK version: [0-9]+\.[0-9]+\.[0-9]+[^ ]*' <<< "$out" | sed -n 1p || true
}

floor_version=$(version_of "$floor_dart" --version)
[ -n "$floor_version" ] || die "$floor_dart --version printed no Dart version"
pinned_version=$(version_of fvm dart --version)
[ -n "$pinned_version" ] || die "fvm dart --version printed no Dart version"

echo "floor: $floor_version"
echo "pinned: $pinned_version"
[ "$floor_version" != "$pinned_version" ] || die "the floor SDK and the pinned SDK both run $floor_version"
echo "ok: the floor SDK runs a different Dart from the pinned SDK"
