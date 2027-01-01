#!/usr/bin/env bash
# Builds what runs the arm64 machine: a QEMU whose accelerator Rootstock translates arm64
# code inside a KVM machine, the program of Rootstock it loads, and the firmware.
#
# tool/versions.env pins each part and says what it is. QEMU is built by reims-vgpu's own
# installer, in folders of this build alone; Rootstock and the firmware are their releases,
# by digest. The output folder is an arm64 image folder: qemu-system-aarch64,
# rootstock.bin, ambrosia.bin, Config.cpio (the guest's kernel additions for reims-vgpu's
# graphics device, made from the same commit as QEMU), packages.txt (the Ubuntu packages
# of every library QEMU loads) and arch. pack_image.sh packs it, so that a row can fetch
# it instead of building it. The folder appears only when the build succeeded.
#
# The archive is published as it is, so the folder also holds what the licences of its
# parts ask of a program that is passed on: licenses/, with each project's own licence
# texts and the notices of what is linked into it, and SOURCES.txt, which says where the
# source of every part is. The GPL and LGPL parts (QEMU, reims-vgpu with Graft's kext,
# Rootstock, Ambrosia) are offered at the places SOURCES.txt names; Rootstock's decoder
# tables come from Arm's specification under a licence that asks its notice to travel
# with them (spec/LICENSE-ARM). The Rust crates and Rust's standard library linked into
# reims-vgpu are listed by upstream's release of the commit ours is built on, which holds
# no crate of ours besides: that release is fetched for these files alone.
#
# The build and the rows must run the same Ubuntu, since QEMU is bound to the libraries
# of the one it was built on: both take ubuntu-26.04. The host needs Rust, which a hosted
# runner has. The build takes about 20 minutes there.
#
# Usage: build_arm64_emulator.sh <work folder> <output folder>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
[ $# -eq 2 ] || { echo "usage: $0 <work folder> <output folder>" >&2; exit 2; }
source "$root/tool/versions.env"
out="$2"
rm -rf "${1:?}" "${out:?}" "$out.part"
mkdir -p "$1" "$out.part"
work="$(cd "$1" && pwd)"
source="$work/reims-vgpu"
began=$SECONDS

# The installer adds what else QEMU's build needs. These are for Config.cpio and the firmware.
bash "$root/tool/ci/apt_install.sh" git make clang lld cpio python3 unzip

releases=https://github.com/steelbrain
bash "$root/tool/fetch_verified.sh" "$releases/rootstock/releases/download/v$ROOTSTOCK_VERSION/rootstock-$ROOTSTOCK_VERSION-x86_64.tar.gz" \
  "$ROOTSTOCK_SHA256_LINUX_X64" "$work/rootstock.tar.gz"
bash "$root/tool/fetch_verified.sh" "$releases/ambrosia/releases/download/v$AMBROSIA_VERSION/ambrosia-$AMBROSIA_VERSION.zip" \
  "$AMBROSIA_SHA256" "$work/ambrosia.zip"
bash "$root/tool/fetch_verified.sh" "$releases/reims-vgpu/releases/download/$REIMS_VGPU_RELEASE/reims-vgpu-${REIMS_VGPU_RELEASE#nightly-}-linux-x86_64.tar.gz" \
  "$REIMS_VGPU_RELEASE_SHA256_LINUX_X64" "$work/reims-release.tar.gz"
mkdir "$work/rootstock" "$work/reims-release"
tar -C "$work/rootstock" --strip-components=1 --no-same-owner -xzf "$work/rootstock.tar.gz"
tar -C "$work/reims-release" --strip-components=1 --no-same-owner -xzf "$work/reims-release.tar.gz"
rm -f "$work/reims-release.tar.gz"
unzip -q "$work/ambrosia.zip" -d "$work/firmware"
cp "$work/rootstock/monitor/monitor.bin" "$out.part/rootstock.bin"
cp "$work/firmware/ambrosia-$AMBROSIA_VERSION/ambrosia.bin" "$out.part/"

# at_commit <folder> <repository> <commit>: the folder holds that commit of our copy.
at_commit() {
  git init -q "$1"
  git -C "$1" fetch -q --depth 1 "https://github.com/whuppi/$2" "$3"
  git -C "$1" checkout -q FETCH_HEAD
  [ "$(git -C "$1" rev-parse HEAD)" = "$3" ] ||
    { echo "::error::macos-vm: whuppi/$2 gave another commit than $3, which tool/versions.env pins" >&2; exit 1; }
}
at_commit "$source" reims-vgpu "$REIMS_VGPU_COMMIT"
# The project names the original QEMU as its submodule, so ours is put in its place by
# hand: the installer builds what is checked out there and fetches nothing over it.
rm -rf "${source:?}/vendor/qemu"
at_commit "$source/vendor/qemu" qemu-reims-vgpu "$REIMS_VGPU_QEMU_COMMIT"
(
  cd "$source"
  # Its checks of the host are for its graphics device, which the machine does not have.
  export REIMS_INSTALL_SKIP_HOST_CHECKS=1
  export XDG_DATA_HOME="$work/data" XDG_CACHE_HOME="$work/cache" CARGO_INSTALL_ROOT="$work/cargo"
  bash scripts/install-ctl.sh --yes
)
cp "$work/data/reims-ctl/qemu/current/bin/qemu-system-aarch64" "$out.part/"
grep -a REIMS_VGPU_LINUX_FLOOR "$out.part/qemu-system-aarch64" > /dev/null ||
  { echo "::error::macos-vm: the QEMU that was built does not read REIMS_VGPU_LINUX_FLOOR, so a row could get no screen from it" >&2; exit 1; }

kexts="$source/guest/prebuilt-arm64e"
make -C "$source/firmware/ambrosia" config-bundle GRAFT="$kexts/Graft-arm64e.kext" \
  REIMS_GRAPHICS="$kexts/ReimsGraphics.kext" RGFXGATE="$kexts/RgfxGate.kext"
cp "$source/firmware/ambrosia/build/Config.cpio" "$out.part/"

# `check=abi` compares the two halves and needs no KVM.
"$out.part/qemu-system-aarch64" -machine none -nodefaults -display none \
  -accel "rootstock,monitor=$out.part/rootstock.bin,check=abi" ||
  { echo "::error::macos-vm: this QEMU and Rootstock $ROOTSTOCK_VERSION do not fit together" >&2; exit 1; }

ldd "$out.part/qemu-system-aarch64" | awk '$3 ~ /^\// { print $3 }' | while IFS= read -r library; do
  path="$(realpath "$library")"
  # A package may record its library with or without the /usr that Ubuntu links to /.
  owner="$(dpkg -S "$path" 2>/dev/null || dpkg -S "${path#/usr}")"
  printf '%s\n' "${owner%%:*}"
done | sort -u > "$out.part/packages.txt"
[ -s "$out.part/packages.txt" ] || { echo "::error::macos-vm: no package was found for the emulator's libraries" >&2; exit 1; }
echo arm64 > "$out.part/arch"

# papers <part> <folder> <names...>: those files and folders, as the part's licences.
papers() {
  local part="$1" from="$2" name to
  shift 2
  to="$out.part/licenses/$part"
  mkdir -p "$to"
  for name in "$@"; do
    [ -e "$from/$name" ] || { echo "::error::macos-vm: $part has no $name, which the archive must carry" >&2; exit 1; }
    cp -R "$from/$name" "$to/"
  done
}
papers reims-vgpu "$source" LICENSE LICENSES
papers qemu "$source/vendor/qemu" LICENSE COPYING COPYING.LIB
papers reims-vgpu-release "$work/reims-release" THIRD-PARTY.txt third-party
papers rootstock "$work/rootstock" LICENSE LICENSES THIRD-PARTY.txt third-party spec
papers ambrosia "$work/firmware/ambrosia-$AMBROSIA_VERSION" LICENSE LICENSES THIRD-PARTY.md

# The commits the releases were built from, as they say it themselves.
rootstock_commit="$(sed -n 's/^commit: //p' "$work/rootstock/VERSION")"
ambrosia_commit="$(cat "$work/firmware/ambrosia-$AMBROSIA_VERSION/COMMIT")"
qemu_base="$(sed -n 's/.*vendor\/qemu at \([0-9a-f]\{40\}\).*/\1/p' "$work/reims-release/THIRD-PARTY.txt" | sed -n 1p)"
reims_base="${REIMS_VGPU_RELEASE##*.}"
if [ -z "$rootstock_commit" ] || [ -z "$ambrosia_commit" ] || [ -z "$qemu_base" ]; then
  echo "::error::macos-vm: a release does not say which commit it was built from, so SOURCES.txt would be incomplete" >&2
  exit 1
fi
cat > "$out.part/SOURCES.txt" <<EOF
The source of every part of this archive, at the place named for it. The licences are in
licenses/. Nothing here is Apple's: the system that this emulator runs is not part of the
archive.

QEMU (qemu-system-aarch64), GPL-2.0, licenses/qemu/
  https://github.com/whuppi/qemu-reims-vgpu at commit $REIMS_VGPU_QEMU_COMMIT
  our patches: https://github.com/whuppi/qemu-reims-vgpu/compare/$qemu_base...$REIMS_VGPU_QEMU_COMMIT

reims-vgpu (linked into QEMU; Config.cpio holds its guest kexts and Graft's), GPL-2.0-or-later
or LGPL-3.0-or-later, licenses/reims-vgpu/
  https://github.com/whuppi/reims-vgpu at commit $REIMS_VGPU_COMMIT
  upstream's release $REIMS_VGPU_RELEASE, plus our patches:
  https://github.com/whuppi/reims-vgpu/compare/$reims_base...$REIMS_VGPU_COMMIT
  Graft's source is guest/graft in that repository.
  The Rust crates and Rust's standard library linked in: licenses/reims-vgpu-release/, which is
  upstream's list for its own release of the same base commit. It names more than this archive
  holds (reims-util, fonts, another Rootstock).

Rootstock $ROOTSTOCK_VERSION (rootstock.bin), GPL-2.0-or-later or LGPL-3.0-or-later,
licenses/rootstock/
  https://github.com/whuppi/rootstock at commit $rootstock_commit
  the release: https://github.com/steelbrain/rootstock/releases/tag/v$ROOTSTOCK_VERSION
  (sha256 $ROOTSTOCK_SHA256_LINUX_X64), unchanged.

Ambrosia $AMBROSIA_VERSION (ambrosia.bin), GPL-2.0-or-later or LGPL-3.0-or-later,
licenses/ambrosia/
  https://github.com/whuppi/ambrosia at commit $ambrosia_commit
  the release: https://github.com/steelbrain/ambrosia/releases/tag/v$AMBROSIA_VERSION
  (sha256 $AMBROSIA_SHA256), unchanged.
EOF
mv "$out.part" "$out"
echo "macos-vm: the emulator is built, after $(((SECONDS - began) / 60)) minutes"
ls -lh "$out"
