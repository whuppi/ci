#!/usr/bin/env bash
# Packs an image folder into encrypted pieces, and pushes such pieces to a registry
# when it is called with `push`. Packing uploads nothing.
#
#   pack   tars the files build_image.sh made, cuts the stream every 512 MiB,
#          compresses each piece (zstd), encrypts it (openssl, AES-256 with a key
#          derived by PBKDF2) and seals it (image_pieces.py). The pieces folder then
#          holds piece-0001.bin and on, and index.txt; the image cannot be read from
#          it without the key.
#   push   checks every seal, pushes the folder as the layers of one manifest and
#          prints the manifest's digest, the only name fetch_image.sh takes. A folder
#          that holds anything but sealed, encrypted pieces is refused. A push that
#          broke off is run again: the registry keeps the layers it already has.
#
# The key is MACOS_VM_IMAGE_KEY in the environment, 32 characters or more, for both. It
# is never an argument of a command and is never printed.
#
# Input by environment, for `push`:
#   MACOS_VM_REGISTRY_USER, MACOS_VM_REGISTRY_TOKEN
#                 the login; with no token the login oras already has is used
#   RESULT_FILE   when set, a file that gets digest=<sha256:…>
#
# Usage: pack_image.sh pack <image folder> <pieces folder>
#        pack_image.sh push <pieces folder> <registry>/<repository>:<tag>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/macos_vm_lib.sh"
source "$here/registry_lib.sh"

usage() {
  echo "usage: $0 pack <image folder> <pieces folder> | push <pieces folder> <registry>/<repository>:<tag>" >&2
  exit 2
}

pack() {
  local image="$1" out="$2" name raw number=0 piece arch files=()
  arch="$(image_arch "$image")"
  while IFS= read -r name; do
    [ -f "$image/$name" ] || vm_fail "$image holds no $name; build_image.sh makes the image folder"
    files+=("$name")
  done < <(image_files "$arch")
  if [ -d "$out" ] && [ -n "$(ls -A "$out")" ]; then vm_fail "$out is not empty; give a new folder for the pieces"; fi
  # The unencrypted cuts wait outside the pieces folder.
  rm -rf "$out.raw"
  mkdir -p "$out" "$out.raw"
  # -S: the arm64 disk is a raw file with holes.
  tar -S -cf - -C "$image" "${files[@]}" | split -b 536870912 -a 4 - "$out.raw/"
  for raw in "$out.raw"/*; do
    number=$((number + 1))
    piece="$(printf 'piece-%04d.bin' "$number")"
    zstd -q -3 -T0 -c "$raw" | encrypt_to "$out/$piece"
    rm -f "$raw"
    echo "macos-vm: packed $piece"
  done
  rmdir "$out.raw"
  python3 "$here/image_pieces.py" seal "$out"
  du -sh "$out"
}

push() {
  local pieces="$1" ref="$2" list name layers digest work
  case "$ref" in
    *@* | *[!A-Za-z0-9._:/-]*) vm_fail "push takes <registry>/<repository>:<tag>, got '$ref'" ;;
    */*:*) ;;
    *) vm_fail "push takes <registry>/<repository>:<tag>, got '$ref'" ;;
  esac
  list="$(python3 "$here/image_pieces.py" names "$pieces")"
  [ "$(ls -A "$pieces" | sort)" = "$(printf 'index.txt\n%s\n' "$list" | sort)" ] ||
    vm_fail "$pieces holds something other than index.txt and the pieces it lists; nothing was pushed"
  layers=(index.txt:text/plain)
  while IFS= read -r name; do
    # openssl starts every file it encrypted with this word.
    [ "$(head -c 8 "$pieces/$name" | tr -d '\0')" = Salted__ ] || vm_fail "$name is not encrypted; nothing was pushed"
    layers+=("$name:application/octet-stream")
  done <<< "$list"
  python3 "$here/image_pieces.py" check "$pieces"
  get_oras "$ref"
  work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/macos-vm-push.XXXXXX")"
  (cd "$pieces" && oras push --artifact-type application/vnd.whuppi.macos-vm.v1 \
    --export-manifest "$work/manifest.json" "$ref" "${layers[@]}")
  digest="sha256:$(sha256_of "$work/manifest.json")"
  rm -rf "${work:?}"
  echo "macos-vm: pushed ${ref%:*}@$digest"
  write_result digest "$digest"
}

[ $# -eq 3 ] || usage
case "$1" in
  pack) need_image_key; pack "$2" "$3" ;;
  push) need_image_key; push "$2" "$3" ;;
  *) usage ;;
esac
