#!/usr/bin/env bash
# Tests: fetch_image.sh pack_image.sh registry_lib.sh
# Proves the encrypted image's way through a registry offline: a stub of oras serves
# files of a folder, and openssl, zstd and tar are real. A good image is unpacked; a
# missing key, a tag, a wrong piece, a wrong seal, a hanging download and another arch
# are refused; and pack_image.sh pushes nothing that is not encrypted and sealed.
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
  "blob push") cp "$4" "$REGISTRY/$(openssl dgst -sha256 -r "$4" | cut -d' ' -f1)" ;;
  "manifest push") cp "$6" "$REGISTRY/manifest.json" ;;
esac
case "$1 $2" in
  "manifest fetch") cp "$REGISTRY/manifest.json" "$4" ;;
  "push "*) echo pushed > "$5" ;;
  "blob fetch") sleep "${BLOB_SLEEP:-0}"; cp "$REGISTRY/${5##*sha256:}" "$4" ;;
esac
STUB
chmod +x "$dir/bin/oras"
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

# serve <pieces folder>: puts the folder into the registry and sets digest.
serve() {
  digest="$(python3 - "$1" "$dir/registry" <<'PYTHON'
import hashlib, json, os, shutil, sys
source, registry = sys.argv[1:]
layers = []
for name in sorted(os.listdir(source)):
    data = open(os.path.join(source, name), "rb").read()
    sha = hashlib.sha256(data).hexdigest()
    shutil.copy(os.path.join(source, name), os.path.join(registry, sha))
    layers.append({"digest": "sha256:" + sha, "annotations": {"org.opencontainers.image.title": name}})
manifest = json.dumps({"layers": layers}).encode()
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
    REGISTRY_CACHE_MARKER="$dir/marker" MACOS_VM_IMAGE_DIR="$dir/got" MACOS_VM_IMAGE_KEY="$key" \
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
has "$dir/out" "arm64 was asked for"
ok "an image of another arch is refused"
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
# --- the system of arm64: streamed both ways --------------------------------

mkdir -p "$dir/system"
echo arm64-system > "$dir/system/arch"
for name in config.json nvram.bin; do echo "this is $name" > "$dir/system/$name"; done
head -c 40000 /dev/urandom > "$dir/system/disk.img"
rm -rf "$dir/registry"
mkdir "$dir/registry"
run 0 pack_image.sh RESULT_FILE="$dir/result" MACOS_VM_PIECE_BYTES=9000 -- stream "$dir/system" "$dir/work" ghcr.io/o/image:x
digest="sha256:$(openssl dgst -sha256 -r "$dir/registry/manifest.json" | cut -d' ' -f1)"
has "$dir/result" "digest=$digest"
[ "$(ls "$dir/work")" = manifest.json ] || { ls "$dir/work" >&2; fail "pieces are left after the stream"; }
ok "an image is packed and pushed piece by piece, and no piece stays"
fresh
run 0 fetch_image.sh INPUTS_ARCH=arm64-system --
for name in "$dir"/system/*; do cmp "$name" "$dir/got/${name##*/}" || fail "${name##*/} came back changed"; done
[ ! -e "$dir/got.pieces" ] || fail "the pieces are still there"
ok "what was streamed in comes back, every file as it was"
fresh
run 1 fetch_image.sh INPUTS_ARCH=arm64-system MACOS_VM_IMAGE_KEY="another key, also longer than 32 characters" --
has "$dir/out" "the seal of piece-0001.bin does not match"
[ ! -e "$dir/got" ] || fail "an image with a wrong seal was unpacked"
ok "a streamed piece with a wrong seal is refused"
fresh
run 1 fetch_image.sh INPUTS_ARCH=arm64-system BLOB_SLEEP=20 MACOS_VM_PIECE_LIMIT=0.2 --
has "$dir/out" "could not be fetched with the hash"
[ ! -e "$dir/got" ] || fail "an image that did not come was unpacked"
ok "a streamed download that hangs is red at its limit"
fresh
echo "fetch_image_test: all cases pass"
