#!/usr/bin/env bash
# Builds the emulator of the arm64 machine and fetches an installed arm64 macOS for it.
#
# The emulator is built by build.sh of a pinned commit of
# github.com/steelbrain/experiment-macOS-arm64-on-linux-x86, which pins its own sources.
# The system is Cirrus Labs' public macOS image, pulled with go-diskimages/tart-oci at a
# pinned commit. Into the output folder go the files of an arm64 image folder, except
# ssh_host.pub; packages.txt names the Ubuntu packages of every library the emulator
# loads. The host needs Go and Rust, which a hosted runner has.
#
# Usage: build_arm64_emulator.sh <work folder> <output folder>
set -euo pipefail

emulator_commit=300438153ef68adc65f6d86ec3fa6c850b81e64b
puller_commit=0a202353520d97da9b424ca1db2e245bbad71db3
system=ghcr.io/cirruslabs/macos-golden-gate-vanilla:27.2

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -eq 2 ] || { echo "usage: $0 <work folder> <output folder>" >&2; exit 2; }
mkdir -p "$1" "$2"
work="$(cd "$1" && pwd)"
out="$(cd "$2" && pwd)"

bash "$here/../../../tool/ci/apt_install.sh" build-essential git ninja-build pkg-config flex bison bzip2 cmake \
  python3-venv python3-tomli libglib2.0-dev libpixman-1-dev libslirp-dev zlib1g-dev device-tree-compiler libfdt-dev \
  libgnutls28-dev libpipewire-0.3-dev libpulse-dev libasound2-dev libusb-1.0-0-dev libspice-server-dev \
  libspice-protocol-dev libvulkan-dev libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxi-dev libxfixes-dev \
  libxss-dev libxtst-dev libxkbcommon-dev libwayland-dev wayland-protocols libdecor-0-dev libgl1-mesa-dev \
  libegl1-mesa-dev libdrm-dev libgbm-dev libdbus-1-dev libudev-dev libgtk-3-dev clang lld cpio

echo "macos-vm: building the emulator"
git init -q "$work/emulator"
git -C "$work/emulator" fetch -q --depth 1 https://github.com/steelbrain/experiment-macOS-arm64-on-linux-x86 "$emulator_commit"
git -C "$work/emulator" checkout -q FETCH_HEAD
WORK="$work/build" CONFIRM=1 bash "$work/emulator/scripts/build.sh"
cp "$work/build/reims-vgpu/build/qemu-aarch64/qemu-system-aarch64" "$work/build/ambrosia/target/ambrosia.bin" \
  "$work/build/reims-vgpu/firmware/ambrosia/build/Config.cpio" "$out/"

ldd "$out/qemu-system-aarch64" | awk '$3 ~ /^\// { print $3 }' | while IFS= read -r library; do
  path="$(readlink -f "$library")"
  # A package may record its library with or without the /usr that Ubuntu links to /.
  owner="$(dpkg -S "$path" 2>/dev/null || dpkg -S "${path#/usr}")"
  printf '%s\n' "${owner%%:*}"
done | sort -u > "$out/packages.txt"
[ -s "$out/packages.txt" ] || { echo "::error::macos-vm: no package was found for the emulator's libraries" >&2; exit 1; }

echo "macos-vm: fetching $system"
mkdir -p "$work/pull"
cat > "$work/pull/main.go" <<'GO'
package main

import (
	"context"
	"log"
	"os"

	tartoci "github.com/go-diskimages/tart-oci"
)

func main() {
	if err := tartoci.Pull(context.Background(), os.Args[1], os.Args[2], os.Stdout); err != nil {
		log.Fatal(err)
	}
}
GO
(
  cd "$work/pull"
  export GOTOOLCHAIN=auto
  [ -f go.mod ] || go mod init pull
  go get "github.com/go-diskimages/tart-oci@$puller_commit"
  go build -o pull .
  ./pull "$system" "$work/system" > pull.log 2>&1 || { tail -n 20 pull.log >&2; exit 1; }
)
if [ -f "$work/system/disk.raw" ]; then mv "$work/system/disk.raw" "$work/system/disk.img"; fi
mv "$work/system/disk.img" "$out/disk.img"
# The machine reads this file without its first 16 KiB, as boot-ambrosia.sh trims it.
dd if="$work/system/nvram.bin" of="$out/aux.img" bs=16384 skip=1
python3 - "$work/system/config.json" > "$out/ecid" <<'PYTHON'
import base64
import json
import plistlib
import sys

with open(sys.argv[1], encoding="utf8") as config:
    print(plistlib.loads(base64.b64decode(json.load(config)["ecid"]))["ECID"])
PYTHON
echo arm64 > "$out/arch"
ls -lh "$out"
