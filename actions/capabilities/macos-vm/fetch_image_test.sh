#!/usr/bin/env bash
# Tests: fetch_image.sh pack_image.sh registry_lib.sh
# Proves an image's way through a registry offline, both kinds: a stub of oras serves
# files of a folder, a stub of split stands for GNU split's --filter, which a Mac lacks,
# and openssl, zstd and tar are real. A good image is unpacked; a missing key, a tag, a
# wrong piece, a wrong seal, a hanging download, another arch and the other kind of
# archive are refused; an arm64 image is packed, pushed and fetched with no key; and
# pack_image.sh pushes nothing that is neither sealed nor a plain arm64 emulator.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'chmod -R u+w "$dir"; rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/image" "$dir/pieces" "$dir/registry"
key="a key of the test, longer than 32 characters"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

cat > "$dir/bin/oras" <<'STUB'
#!/usr/bin/env bash
echo "oras $*" >> "$CALLS"
case "$1 $2" in
  "manifest fetch") cp "$REGISTRY/manifest.json" "$4" ;;
  "push "*) echo pushed > "$5" ;;
  "blob fetch") sleep "${BLOB_SLEEP:-0}"; cp "$REGISTRY/${5##*sha256:}" "$4" ;;
esac
STUB
cat > "$dir/bin/split" <<'STUB'
#!/usr/bin/env python3
import os, subprocess, sys

words = sys.argv[1:]
size = int(words[words.index("-b") + 1])
command = [word for word in words if word.startswith("--filter=")][0][len("--filter="):]
data = sys.stdin.buffer.read()
for number, start in enumerate(range(0, len(data), size), 1):
    env = dict(os.environ, FILE="%s%04d.bin" % (words[-1], number))
    subprocess.run([os.environ["SHELL"], "-c", command], input=data[start:start + size], env=env, check=True)
STUB
chmod +x "$dir/bin/oras" "$dir/bin/split"
: > "$dir/marker"

# An image of small files, packed as pack_image.sh packs it, with smaller cuts.
echo x64 > "$dir/image/arch"
for name in OVMF_CODE.fd OVMF_VARS.fd OpenCore.qcow2 ssh_host.pub disk.qcow2; do echo "this is $name" > "$dir/image/$name"; done
(cd "$dir/image" && COPYFILE_DISABLE=1 tar -cf "$dir/image.tar" -- *)
split -b 6000 "$dir/image.tar" "$dir/cut-"
number=0
for cut in "$dir"/cut-*; do
  number=$((number + 1))
  zstd -q -c "$cut" | MACOS_VM_IMAGE_KEY="$key" openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -md sha256 \
    -pass env:MACOS_VM_IMAGE_KEY -salt -out "$dir/pieces/$(printf 'piece-%04d.bin' "$number")"
done
MACOS_VM_IMAGE_KEY="$key" python3 "$here/image_pieces.py" seal "$dir/pieces"

# serve <pieces folder> [<manifest's type>]: puts the folder into the registry and sets digest.
serve() {
  digest="$(python3 - "$1" "$dir/registry" "${2:-}" <<'PYTHON'
import hashlib, json, os, shutil, sys
source, registry, kind = sys.argv[1:]
layers = []
for name in sorted(os.listdir(source)):
    data = open(os.path.join(source, name), "rb").read()
    sha = hashlib.sha256(data).hexdigest()
    shutil.copy(os.path.join(source, name), os.path.join(registry, sha))
    layers.append({"digest": "sha256:" + sha, "annotations": {"org.opencontainers.image.title": name}})
manifest = json.dumps(dict({"layers": layers}, **({"artifactType": kind} if kind else {}))).encode()
open(os.path.join(registry, "manifest.json"), "wb").write(manifest)
print("sha256:" + hashlib.sha256(manifest).hexdigest())
PYTHON
)"
}

# run <expected exit> <script> [VAR=value...] -- [arguments]
run() {
  local want="$1" script="$2" got=0 vars=()
  shift 2
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  : > "$dir/calls"
  env PATH="$dir/bin:$PATH" CALLS="$dir/calls" REGISTRY="$dir/registry" RUNNER_TEMP="$dir" MACOS_VM_ORAS_DIR="$dir/bin" \
    REGISTRY_CACHE_MARKER="$dir/marker" MACOS_VM_IMAGE_DIR="$dir/got" MACOS_VM_IMAGE_KEY="$key" COPYFILE_DISABLE=1 \
    INPUTS_IMAGE="ghcr.io/o/image@$digest" ${vars[@]+"${vars[@]}"} bash "$here/$script" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "$script: exit $got, expected $want"; }
}
fresh() { if [ -d "$dir/got" ]; then chmod -R u+w "$dir/got"; fi; rm -rf "$dir/got" "$dir/got.pieces" "$dir/got.part"; }

serve "$dir/pieces"
run 0 fetch_image.sh --
for name in "$dir"/image/*; do cmp "$name" "$dir/got/${name##*/}" || fail "${name##*/} came back changed"; done
[ ! -e "$dir/got.pieces" ] || fail "the pieces are still there"
ok "a good image is fetched, checked and unpacked"
fresh

run 1 fetch_image.sh MACOS_VM_IMAGE_KEY= --
has "$dir/out" "MACOS_VM_IMAGE_KEY is not set"
[ ! -s "$dir/calls" ] || fail "something was fetched with no key"
ok "a missing key is an error that says so, before anything is fetched"
run 1 fetch_image.sh MACOS_VM_IMAGE_KEY="another key, also longer than 32 characters" --
has "$dir/out" "the seal of piece-0001.bin does not match"
if grep -F "$key" "$dir/out" > /dev/null; then fail "the key is in the log"; fi
ok "another key is refused at the seal, before anything is decrypted"
fresh
run 1 fetch_image.sh INPUTS_IMAGE=ghcr.io/o/image:latest --
has "$dir/out" "named by its digest"
ok "a tag is refused"
run 1 fetch_image.sh INPUTS_ARCH=arm64 --
has "$dir/out" "the archive is encrypted, and one for arm64 is plain; nothing was unpacked"
[ ! -e "$dir/got" ] || fail "the wrong kind was unpacked"
ok "an encrypted archive is refused where an arm64 one, which is plain, is wanted"
fresh
run 1 fetch_image.sh BLOB_SLEEP=20 MACOS_VM_PIECE_LIMIT=0.2 --
has "$dir/out" "not every piece of the image came"
ok "a download that hangs is red at its limit"
fresh

# The registry gives other bytes for a layer than the manifest names.
first="$(openssl dgst -sha256 -r "$dir/pieces/piece-0001.bin" | cut -d' ' -f1)"
echo "other bytes" > "$dir/registry/$first"
run 1 fetch_image.sh --
has "$dir/out" "piece-0001.bin could not be fetched with the hash"
ok "a piece with the wrong hash is refused"
fresh

# Two pieces change places: every hash is right, and the seals are not.
cp -R "$dir/pieces" "$dir/swapped"
mv "$dir/swapped/piece-0001.bin" "$dir/swapped/hold"
mv "$dir/swapped/piece-0002.bin" "$dir/swapped/piece-0001.bin"
mv "$dir/swapped/hold" "$dir/swapped/piece-0002.bin"
serve "$dir/swapped"
run 1 fetch_image.sh --
has "$dir/out" "the seal of piece-0001.bin does not match"
[ ! -e "$dir/got" ] || fail "an image with a wrong seal was unpacked"
ok "a piece in another's place is refused at the seal"

# --- pack_image.sh push ----------------------------------------------------

run 0 pack_image.sh RESULT_FILE="$dir/result" -- push "$dir/pieces" ghcr.io/o/image:x
has "$dir/calls" "ghcr.io/o/image:x index.txt:text/plain piece-0001.bin:application/octet-stream"
has "$dir/result" "digest=sha256:$(echo pushed | openssl dgst -sha256 -r | cut -d' ' -f1)"
ok "sealed, encrypted pieces are pushed, and the manifest's digest is the result"
no_push() { if grep -F "oras push" "$dir/calls" > /dev/null; then fail "something was pushed"; fi; }
run 1 pack_image.sh -- push "$dir/swapped" ghcr.io/o/image:x
no_push
ok "pieces with a wrong seal are not pushed"
cp -R "$dir/pieces" "$dir/plain"
echo "a plain file" > "$dir/plain/piece-0002.bin"
run 1 pack_image.sh -- push "$dir/plain" ghcr.io/o/image:x
has "$dir/out" "piece-0002.bin is not encrypted; nothing was pushed"
no_push
ok "a piece that is not encrypted is not pushed"
cp -R "$dir/pieces" "$dir/more"
echo x > "$dir/more/disk.qcow2"
run 1 pack_image.sh -- push "$dir/more" ghcr.io/o/image:x
has "$dir/out" "something other than index.txt"
no_push
ok "a folder that holds anything else is not pushed"
run 1 pack_image.sh MACOS_VM_IMAGE_KEY= -- pack "$dir/image" "$dir/new"
has "$dir/out" "MACOS_VM_IMAGE_KEY is not set"
ok "packing with no key is an error that says so"

# --- the plain arm64 archive ---------------------------------------------------

plain_type=application/vnd.whuppi.macos-vm.plain.v1
mkdir -p "$dir/arm/licenses/qemu"
echo arm64 > "$dir/arm/arch"
for name in qemu-system-aarch64 rootstock.bin ambrosia.bin Config.cpio packages.txt SOURCES.txt; do echo "this is $name" > "$dir/arm/$name"; done
echo "the licence" > "$dir/arm/licenses/qemu/COPYING"

run 0 pack_image.sh MACOS_VM_IMAGE_KEY= -- pack "$dir/arm" "$dir/arm-pieces"
[ "$(head -c 4 "$dir/arm-pieces/piece-0001.bin" | od -An -tx1 | tr -d ' \n')" = 28b52ffd ] || fail "a plain piece is not compressed alone"
has "$dir/arm-pieces/index.txt" "piece-0001.bin plain"
ok "an arm64 image is packed with no key, plain"
run 0 pack_image.sh MACOS_VM_IMAGE_KEY= -- push "$dir/arm-pieces" ghcr.io/o/image:x
has "$dir/calls" "oras push --artifact-type $plain_type"
has "$dir/calls" "index.txt:text/plain piece-0001.bin:application/octet-stream"
ok "and pushed with no key, and the manifest says it is plain"
run 0 pack_image.sh -- push "$dir/pieces" ghcr.io/o/image:x
has "$dir/calls" "oras push --artifact-type application/vnd.whuppi.macos-vm.v1"
ok "an encrypted push keeps its type"

serve "$dir/arm-pieces" "$plain_type"
fresh
run 0 fetch_image.sh INPUTS_ARCH=arm64 MACOS_VM_IMAGE_KEY= --
diff -r "$dir/arm" "$dir/got" -x digest > /dev/null || fail "the plain image came back changed: $(diff -r "$dir/arm" "$dir/got" -x digest)"
ok "it is fetched with no key, its licences and SOURCES.txt with it"
fresh
run 1 fetch_image.sh --
has "$dir/out" "the archive is plain, and one for x64 is encrypted; nothing was unpacked"
ok "a plain archive is refused where an x64 one, which is encrypted, is wanted"
fresh
serve "$dir/arm-pieces" something/else
run 1 fetch_image.sh INPUTS_ARCH=arm64 --
has "$dir/out" "which is no image"
ok "a manifest of another type is refused"

# pieces_of <out> <folder> [<entries>...]: a plain pieces folder made by hand of those files.
pieces_of() {
  local out="$1" from="$2"
  shift 2
  mkdir -p "$out"
  (cd "$from" && COPYFILE_DISABLE=1 tar -cf - "$@") | zstd -q -c > "$out/piece-0001.bin"
  printf 'format 1\nid 00\npieces 1\npiece-0001.bin plain\n' > "$out/index.txt"
}
pieces_of "$dir/bare" "$dir/arm" arch qemu-system-aarch64 rootstock.bin ambrosia.bin Config.cpio packages.txt
serve "$dir/bare" "$plain_type"
fresh
run 1 fetch_image.sh INPUTS_ARCH=arm64 --
has "$dir/out" "holds no SOURCES.txt or no licenses folder"
[ ! -e "$dir/got" ] || fail "an image without its papers was unpacked"
ok "a plain archive without its licences and SOURCES.txt is refused"

echo macos > "$dir/arm/disk.qcow2"
pieces_of "$dir/smuggled" "$dir/arm" arch qemu-system-aarch64 disk.qcow2 licenses
run 1 pack_image.sh MACOS_VM_IMAGE_KEY= -- push "$dir/smuggled" ghcr.io/o/image:x
has "$dir/out" "this one holds 'disk.qcow2'; nothing was pushed"
no_push
rm "$dir/arm/disk.qcow2"
mkdir "$dir/x64-inside"
echo x64 > "$dir/x64-inside/arch"
pieces_of "$dir/x64-plain" "$dir/x64-inside" arch
run 1 pack_image.sh MACOS_VM_IMAGE_KEY= -- push "$dir/x64-plain" ghcr.io/o/image:x
has "$dir/out" "only an arm64 archive is published plain; nothing was pushed"
no_push
cp -R "$dir/arm-pieces" "$dir/uncompressed"
echo "a plain file" > "$dir/uncompressed/piece-0001.bin"
run 1 pack_image.sh MACOS_VM_IMAGE_KEY= -- push "$dir/uncompressed" ghcr.io/o/image:x
has "$dir/out" "is not a compressed piece; nothing was pushed"
no_push
ok "a plain push holds the emulator alone: no disk, no x64 image, no other bytes"
rm "$dir/arm/SOURCES.txt"
run 1 pack_image.sh MACOS_VM_IMAGE_KEY= -- pack "$dir/arm" "$dir/new"
has "$dir/out" "holds no SOURCES.txt or no licenses folder"
ok "an arm64 image without its papers is not packed"
echo "fetch_image_test: all cases pass"
