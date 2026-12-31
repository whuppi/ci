#!/usr/bin/env bash
# Pulls one of Cirrus Labs' public macOS images and writes its raw disk, on Linux.
#
# The image is pulled by the manifest digest tool/versions.env pins for it, never by its
# tag: CIRRUS_<NAME>_<TAG>_DIGEST, in upper case with _ for every other character.
# pull_tart_image.go does the work and says which bytes it checks against which digest;
# it prints the time and the MB per second.
#
# Into the folder go disk.img, config.json, nvram.bin and digest; a folder that has the
# same digest already is used as it is. The host needs Go.
#
# Input by environment: MACOS_VM_PULL_LAYERS, how many layers are fetched at once
# (default 12).
#
# Usage: pull_tart_image.sh <name>:<tag> <folder>
: "${MACOS_VM_LAYER_LIMIT:=600}"   # seconds one try of one layer may take
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -eq 2 ] || { echo "usage: $0 <name>:<tag> <folder>" >&2; exit 2; }
name="$1"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
source "$here/macos_vm_lib.sh"
source "$(ci_root)/tool/versions.env"

pin="CIRRUS_$(printf '%s' "$name" | tr 'a-z' 'A-Z' | tr -c 'A-Z0-9' '_')_DIGEST"
digest="${!pin:-}"
[ -n "$digest" ] || vm_fail "tool/versions.env pins no $pin, so $name is not pulled"
if [ -f "$out/digest" ] && [ "$(cat "$out/digest")" = "$digest" ]; then
  echo "macos-vm: $out already holds $name"
  exit 0  # passes: an earlier run checked and wrote the same digest
fi

work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
cp "$here/pull_tart_image.go" "$work/main.go"
(
  cd "$work"
  export GOTOOLCHAIN=auto
  go mod init pull
  go get github.com/go-compressions/lz4@v0.8.0
  go build -o pull .
)

echo "macos-vm: pulling $name, $digest"
rm -f "$out/digest"
"$work/pull" "cirruslabs/${name%%:*}" "$digest" "$out" "${MACOS_VM_PULL_LAYERS:-12}" "$MACOS_VM_LAYER_LIMIT"
printf '%s\n' "$digest" > "$out/digest"
ls -lsh "$out"
