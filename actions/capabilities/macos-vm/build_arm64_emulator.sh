#!/usr/bin/env bash
# Builds the emulator of the arm64 machine and its firmware.
#
# build.sh of a pinned commit of
# github.com/steelbrain/experiment-macOS-arm64-on-linux-x86 does it, which pins its own
# sources. The output folder is an arm64 image folder: qemu-system-aarch64,
# ambrosia.bin, Config.cpio, packages.txt (the Ubuntu packages of every library the
# emulator loads) and arch. pack_image.sh packs it, so that a row can fetch it instead of
# building it. The folder appears only when the build succeeded. The host needs Rust,
# which a hosted runner has.
#
# Usage: build_arm64_emulator.sh <work folder> <output folder>
set -euo pipefail

emulator_commit=300438153ef68adc65f6d86ec3fa6c850b81e64b

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -eq 2 ] || { echo "usage: $0 <work folder> <output folder>" >&2; exit 2; }
out="$2"
rm -rf "${1:?}" "${out:?}" "$out.part"
mkdir -p "$1" "$out.part"
work="$(cd "$1" && pwd)"
began=$SECONDS

bash "$here/../../../tool/ci/apt_install.sh" build-essential git ninja-build pkg-config flex bison bzip2 cmake \
  python3-venv python3-tomli libglib2.0-dev libpixman-1-dev libslirp-dev zlib1g-dev device-tree-compiler libfdt-dev \
  libgnutls28-dev libpipewire-0.3-dev libpulse-dev libasound2-dev libusb-1.0-0-dev libspice-server-dev \
  libspice-protocol-dev libvulkan-dev libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxi-dev libxfixes-dev \
  libxss-dev libxtst-dev libxkbcommon-dev libwayland-dev wayland-protocols libdecor-0-dev libgl1-mesa-dev \
  libegl1-mesa-dev libdrm-dev libgbm-dev libdbus-1-dev libudev-dev libgtk-3-dev clang lld cpio

git init -q "$work/emulator"
git -C "$work/emulator" fetch -q --depth 1 https://github.com/steelbrain/experiment-macOS-arm64-on-linux-x86 "$emulator_commit"
git -C "$work/emulator" checkout -q FETCH_HEAD
WORK="$work/build" CONFIRM=1 bash "$work/emulator/scripts/build.sh"
cp "$work/build/reims-vgpu/build/qemu-aarch64/qemu-system-aarch64" "$work/build/ambrosia/target/ambrosia.bin" \
  "$work/build/reims-vgpu/firmware/ambrosia/build/Config.cpio" "$out.part/"

ldd "$out.part/qemu-system-aarch64" | awk '$3 ~ /^\// { print $3 }' | while IFS= read -r library; do
  path="$(realpath "$library")"
  # A package may record its library with or without the /usr that Ubuntu links to /.
  owner="$(dpkg -S "$path" 2>/dev/null || dpkg -S "${path#/usr}")"
  printf '%s\n' "${owner%%:*}"
done | sort -u > "$out.part/packages.txt"
[ -s "$out.part/packages.txt" ] || { echo "::error::macos-vm: no package was found for the emulator's libraries" >&2; exit 1; }
echo arm64 > "$out.part/arch"
mv "$out.part" "$out"
echo "macos-vm: the emulator is built, after $(((SECONDS - began) / 60)) minutes"
ls -lh "$out"
