#!/usr/bin/env bash
# Tests: prepare_arm64.sh pull_tart_image.sh build_arm64_emulator.sh
# Proves offline how a row gets the arm64 system and its emulator. The scripts run in a
# copy of their tree with pins of its own; go is a stub that "builds" a stub of the
# puller, git one that brings a stub of QEMU's installer and of the firmware's Makefile.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" > /dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

scripts="$dir/ci/actions/capabilities/macos-vm"
mkdir -p "$scripts" "$dir/ci/tool/ci" "$dir/bin"
cp "$here"/*.sh "$here"/*.go "$here"/*.py "$scripts/"
cp "$root/tool/ci/capability_lib.sh" "$root/tool/ci/wait_lib.sh" "$root/tool/ci/guard_lib.sh" "$dir/ci/tool/ci/"
printf '#!/usr/bin/env bash\necho "apt" >> "$CALLS"\n' > "$dir/ci/tool/ci/apt_install.sh"
pinned="sha256:$(printf '%064d' 7)"
echo "CIRRUS_MACOS_GOLDEN_GATE_XCODE_27_2_DIGEST=\"$pinned\"" > "$dir/pins"
{
  cat "$dir/pins"
  echo 'REIMS_VGPU_COMMIT=c0; REIMS_VGPU_QEMU_COMMIT=c1'
  echo 'ROOTSTOCK_VERSION=9; ROOTSTOCK_SHA256_LINUX_X64=d9; AMBROSIA_VERSION=8; AMBROSIA_SHA256=d8'
  echo 'REIMS_VGPU_RELEASE=nightly-2026-01-01.abc1234; REIMS_VGPU_RELEASE_SHA256_LINUX_X64=d7'
} > "$dir/build-pins"
cp "$dir/build-pins" "$dir/ci/tool/versions.env"
cat > "$dir/ci/tool/fetch_verified.sh" <<'STUB'
echo "fetch $1 $2" >> "$CALLS"
[ -z "${FETCH_FAILS:-}" ] || exit 1
echo archive > "$3"
STUB
cat > "$scripts/fetch_image.sh" <<'STUB'
echo "fetch_image $INPUTS_ARCH $INPUTS_IMAGE" >> "$CALLS"
exit "${FETCH_EXIT:-0}"
STUB

cat > "$dir/bin/go" <<'STUB'
#!/usr/bin/env bash
[ "$1" = build ] || exit 0
cat > "$3" <<'PULLER'
#!/usr/bin/env bash
echo "pull $*" >> "$CALLS"
[ -z "${PULL_FAILS:-}" ] || exit 1
printf '{"diskFormat": "%s"}' "${FORMAT:-raw}" > "$3/config.json"
if [ "${FORMAT:-raw}" = asif ]; then gzip -d -c "$FIXTURE" > "$3/disk.img"; else { head -c 512 /dev/zero; echo "${TABLE-EFI PART}"; } > "$3/disk.img"; fi
PULLER
chmod +x "$3"
STUB
cat > "$dir/bin/git" <<'STUB'
#!/usr/bin/env bash
echo "git $*" >> "$CALLS"
if [ "$1" = init ]; then mkdir -p "$3"; fi
# A folder answers with the commit that was fetched into it; QEMU_COMMIT is another one for QEMU's.
if [ "${3:-}" = fetch ]; then for last; do :; done; echo "$last" > "$2/.fetched"; fi
if [ "${3:-}" = rev-parse ]; then
  case "$2" in */vendor/qemu) echo "${QEMU_COMMIT:-$(cat "$2/.fetched")}" ;; *) cat "$2/.fetched" ;; esac
fi
[ "${3:-}" = checkout ] || exit 0
mkdir -p "$2/scripts" "$2/LICENSES"
for name in LICENSE COPYING COPYING.LIB LICENSES/GPL.txt; do echo "$name of $2" > "$2/$name"; done
[ -z "${NO_PAPER:-}" ] || rm -f "$2/$NO_PAPER"
cat > "$2/scripts/install-ctl.sh" <<'BUILD'
[ -z "${BUILD_FAILS:-}" ] || exit 1
mkdir -p "$XDG_DATA_HOME/reims-ctl/qemu/current/bin"
printf '#!/usr/bin/env bash\n# reads %s\necho "qemu $*" >> "$CALLS"\nexit "${ABI_EXIT:-0}"\n' "${FLOOR_NAME:-REIMS_VGPU_LINUX_FLOOR}" > "$XDG_DATA_HOME/reims-ctl/qemu/current/bin/qemu-system-aarch64"
chmod +x "$XDG_DATA_HOME/reims-ctl/qemu/current/bin/qemu-system-aarch64"
BUILD
STUB
# The archives are stubs, so what unpacks them puts their files in their places.
cat > "$dir/bin/tar" <<'STUB'
#!/usr/bin/env bash
case "$2" in
  */reims-release)
    mkdir -p "$2/third-party/graft"
    echo "the graft licence" > "$2/third-party/graft/LICENSE"
    [ -n "${NO_QEMU_BASE:-}" ] || echo "- QEMU, qemu/: vendor/qemu at $(printf '%040d' 5), from elsewhere" > "$2/THIRD-PARTY.txt"
    [ -z "${NO_QEMU_BASE:-}" ] || echo "no word of it" > "$2/THIRD-PARTY.txt"
    ;;
  *)
    mkdir -p "$2/monitor" "$2/LICENSES" "$2/third-party" "$2/spec"
    echo rootstock > "$2/monitor/monitor.bin"
    echo "commit: rootstockcommit" > "$2/VERSION"
    for name in LICENSE LICENSES/GPL.txt THIRD-PARTY.txt third-party/MIT.txt spec/LICENSE-ARM; do echo "$name" > "$2/$name"; done
    ;;
esac
STUB
cat > "$dir/bin/unzip" <<'STUB'
#!/usr/bin/env bash
mkdir -p "$4/ambrosia-8/LICENSES"
echo ambrosia > "$4/ambrosia-8/ambrosia.bin"
echo ambrosiacommit > "$4/ambrosia-8/COMMIT"
for name in LICENSE LICENSES/GPL.txt THIRD-PARTY.md; do echo "$name" > "$4/ambrosia-8/$name"; done
STUB
cat > "$dir/bin/make" <<'STUB'
#!/usr/bin/env bash
echo "make $*" >> "$CALLS"
mkdir -p "$2/build"
echo bundle > "$2/build/Config.cpio"
STUB
printf '#!/usr/bin/env bash\nprintf "\\tlinux-vdso.so.1 (0x1)\\n\\tlibb.so.1 => /lib/libb.so.1 (0x1)\\n\\tliba.so.0 => /lib/liba.so.0 (0x1)\\n"\n' > "$dir/bin/ldd"
printf '#!/usr/bin/env bash\necho "/usr$1"\n' > "$dir/bin/realpath"
# dpkg knows one library with /usr before its path and the other without.
cat > "$dir/bin/dpkg" <<'STUB'
#!/usr/bin/env bash
case "$2" in
  /usr/lib/libb.so.1) echo "libb1:amd64: $2" ;;
  /lib/liba.so.0) echo "liba0:amd64: $2" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$dir"/bin/*

# run <expected exit> <script> [VAR=value...] -- [arguments]
run() {
  local want="$1" script="$2" got=0 vars=()
  shift 2
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  : > "$dir/calls"
  env -u CIRRUS_MACOS_GOLDEN_GATE_XCODE_27_2_DIGEST PATH="$dir/bin:$PATH" CALLS="$dir/calls" FIXTURE="$here/fixtures/small.asif.gz" INPUTS_IMAGE="" \
    MACOS_VM_SYSTEM_DIR="$dir/system" MACOS_VM_IMAGE_DIR="$dir/image" \
    ${vars[@]+"${vars[@]}"} bash "$scripts/$script" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "$script: exit $got, expected $want"; }
}
fresh() { rm -rf "$dir/system" "$dir/image" "$dir/image.build" "$dir/image.part"; }

# --- the pull --------------------------------------------------------------

run 1 pull_tart_image.sh -- macos-golden-gate-xcode:27.3 "$dir/system"
has "$dir/out" "pins no CIRRUS_MACOS_GOLDEN_GATE_XCODE_27_3_DIGEST"
hasnt "$dir/calls" "pull "
ok "an image with no pin is not pulled, and the missing pin is named"
run 1 pull_tart_image.sh PULL_FAILS=1 -- macos-golden-gate-xcode:27.2 "$dir/system"
[ ! -f "$dir/system/digest" ] || fail "a pull that failed left its digest"
ok "a pull that fails is red and leaves nothing a later run would trust"
run 0 pull_tart_image.sh MACOS_VM_LAYER_LIMIT=7 MACOS_VM_PULL_LAYERS=9 -- macos-golden-gate-xcode:27.2 "$dir/system"
has "$dir/calls" "pull cirruslabs/macos-golden-gate-xcode $pinned $dir/system 9 7"
ok "the puller gets the pinned digest, the layers at once and the limit of a try"
run 0 pull_tart_image.sh -- macos-golden-gate-xcode:27.2 "$dir/system"
hasnt "$dir/calls" "pull "
ok "a system that is there with the same digest is not pulled again"

# --- both halves -----------------------------------------------------------

fresh
run 0 prepare_arm64.sh --
has "$dir/out" "it is built here"
has "$dir/calls" "pull cirruslabs/macos-golden-gate-xcode"
hasnt "$dir/calls" "fetch_image"
[ "$(ls "$dir/image" | tr '\n' ' ')" = "Config.cpio SOURCES.txt ambrosia.bin arch licenses packages.txt qemu-system-aarch64 rootstock.bin " ] || { ls "$dir/image" >&2; fail "the emulator's folder holds other files"; }
for paper in reims-vgpu/LICENSE reims-vgpu/LICENSES/GPL.txt qemu/COPYING qemu/COPYING.LIB qemu/LICENSE \
  reims-vgpu-release/THIRD-PARTY.txt reims-vgpu-release/third-party/graft/LICENSE \
  rootstock/LICENSE rootstock/spec/LICENSE-ARM rootstock/third-party/MIT.txt ambrosia/THIRD-PARTY.md ambrosia/LICENSES/GPL.txt; do
  [ -f "$dir/image/licenses/$paper" ] || fail "the archive lacks licenses/$paper"
done
for line in "https://github.com/whuppi/qemu-reims-vgpu at commit c1" "compare/$(printf '%040d' 5)...c1" \
  "https://github.com/whuppi/reims-vgpu at commit c0" "compare/abc1234...c0" "nightly-2026-01-01.abc1234" \
  "https://github.com/whuppi/rootstock at commit rootstockcommit" "(sha256 d9)" \
  "https://github.com/whuppi/ambrosia at commit ambrosiacommit" "(sha256 d8)" "Graft's source is guest/graft"; do
  has "$dir/image/SOURCES.txt" "$line"
done
has "$dir/calls" "fetch https://github.com/steelbrain/reims-vgpu/releases/download/nightly-2026-01-01.abc1234/reims-vgpu-2026-01-01.abc1234-linux-x86_64.tar.gz d7"
[ "$(cat "$dir/image/arch")" = arm64 ] || fail "the emulator's folder does not say arm64"
[ "$(tr '\n' ' ' < "$dir/image/packages.txt")" = "liba0 libb1 " ] || { cat "$dir/image/packages.txt" >&2; fail "wrong packages"; }
[ ! -e "$dir/image.build" ] || fail "the build's own files are still there"
has "$dir/calls" "fetch https://github.com/steelbrain/rootstock/releases/download/v9/rootstock-9-x86_64.tar.gz d9"
has "$dir/calls" "fetch https://github.com/steelbrain/ambrosia/releases/download/v8/ambrosia-8.zip d8"
has "$dir/calls" "https://github.com/whuppi/reims-vgpu c0"
has "$dir/calls" "https://github.com/whuppi/qemu-reims-vgpu c1"
has "$dir/calls" "check=abi"
ok "with no archive named the emulator is built from the pins, and the packages of its libraries are listed"
fresh
run 0 prepare_arm64.sh INPUTS_IMAGE=ghcr.io/o/e@sha256:1 --
has "$dir/calls" "fetch_image arm64 ghcr.io/o/e@sha256:1"
hasnt "$dir/calls" "git "
ok "an archive that is named is fetched, and nothing is built"
fresh
echo 'MACOS_VM_ARM64_EMULATOR="ghcr.io/o/pinned@sha256:2"' > "$dir/other-pins"
run 0 prepare_arm64.sh MACOS_VM_PINS="$dir/other-pins" --
has "$dir/calls" "fetch_image arm64 ghcr.io/o/pinned@sha256:2"
hasnt "$dir/calls" "git "
ok "with none named, the archive tool/versions.env pins is fetched"
fresh
run 1 prepare_arm64.sh INPUTS_IMAGE=ghcr.io/o/e@sha256:1 FETCH_EXIT=1 --
hasnt "$dir/calls" "git "
ok "an archive that cannot be fetched is red, never a reason to build"
fresh
run 1 prepare_arm64.sh PULL_FAILS=1 --
has "$dir/out" "could not be pulled"
ok "a system that cannot be pulled is red"
fresh
run 0 prepare_arm64.sh INPUTS_IMAGE=x FORMAT=asif --
[ "$(head -c 520 "$dir/system/disk.img" | tail -c 8)" = "EFI PART" ] || fail "the ASIF disk was not converted"
[ "$(ls "$dir/system" | tr '\n' ' ')" = "config.json digest disk.img " ] || { ls "$dir/system" >&2; fail "the ASIF image is still there"; }
run 0 prepare_arm64.sh INPUTS_IMAGE=x FORMAT=asif --
hasnt "$dir/calls" "pull "
ok "an ASIF disk is converted once, and only the raw one is kept"
fresh
run 1 prepare_arm64.sh INPUTS_IMAGE=x FORMAT=qcow9 --
has "$dir/out" "has the format 'qcow9'"
ok "a disk of an unknown format is red by name"
fresh
run 1 prepare_arm64.sh INPUTS_IMAGE=x TABLE=nothing --
has "$dir/out" "no EFI PART"
ok "a raw disk with no partition table is red before anything boots"
fresh
run 1 prepare_arm64.sh BUILD_FAILS=1 --
[ ! -e "$dir/image" ] || fail "a build that failed left an emulator"
ok "a build that fails is red and leaves no emulator"
fresh
run 1 prepare_arm64.sh QEMU_COMMIT=c2 --
has "$dir/out" "whuppi/qemu-reims-vgpu gave another commit than c1"
[ ! -e "$dir/image" ] || fail "a build of another QEMU left an emulator"
run 1 prepare_arm64.sh FLOOR_NAME=nothing --
has "$dir/out" "does not read REIMS_VGPU_LINUX_FLOOR"
[ ! -e "$dir/image" ] || fail "a QEMU without our patch left an emulator"
run 1 prepare_arm64.sh FETCH_FAILS=1 --
[ ! -e "$dir/image" ] || fail "a build without its firmware left an emulator"
run 1 prepare_arm64.sh ABI_EXIT=1 --
has "$dir/out" "do not fit together"
[ ! -e "$dir/image" ] || fail "two halves that do not fit left an emulator"
ok "another QEMU than the pinned one, one without our patch, a digest that fails and halves that do not fit are red"
fresh
run 1 prepare_arm64.sh NO_PAPER=COPYING.LIB --
has "$dir/out" "qemu has no COPYING.LIB, which the archive must carry"
[ ! -e "$dir/image" ] || fail "an emulator without a licence was left"
run 1 prepare_arm64.sh NO_QEMU_BASE=1 --
has "$dir/out" "does not say which commit it was built from"
[ ! -e "$dir/image" ] || fail "an emulator with half its sources named was left"
ok "a licence that is missing or a release that names no commit is red"
echo "prepare_arm64_test: all cases pass"
