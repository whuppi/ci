#!/usr/bin/env bash
# Packs an image folder into encrypted pieces, and pushes such pieces to a registry
# when it is called with `push`. Packing uploads nothing.
#
#   pack   tars the files build_image.sh or build_arm64_emulator.sh made, cuts the stream every 512 MiB,
#          compresses each piece (zstd), encrypts it (openssl, AES-256 with a key
#          derived by PBKDF2) and seals it (image_pieces.py). The pieces folder then
#          holds piece-0001.bin and on, and index.txt; the image cannot be read from
#          it without the key.
#   push   checks every seal, pushes the folder as the layers of one manifest and
#          prints the manifest's digest, the only name fetch_image.sh takes. A folder
#          that holds anything but sealed, encrypted pieces is refused. A push that
#          broke off is run again: the registry keeps the layers it already has.
#   stream does both at once, for an image that the disk cannot hold a second time: each
#          piece is packed, sealed, pushed and deleted before the next one is made. It
#          reads the image twice, once to count the pieces, which every seal names.
#          What it pushes is what pack and push make, and it prints the digest. A run
#          that broke off starts again from the first piece.
#
# A sparse file (the raw disk of arm64) is stored with its holes, where tar is GNU's.
#
# The key is MACOS_VM_IMAGE_KEY in the environment, 32 characters or more, for all
# three. It is never an argument of a command and is never printed.
#
# Input by environment, for `push` and `stream`:
#   MACOS_VM_REGISTRY_USER, MACOS_VM_REGISTRY_TOKEN
#                 the login; with no token the login oras already has is used
#   RESULT_FILE   when set, a file that gets digest=<sha256:…>
# Override for the offline test: MACOS_VM_PIECE_BYTES, where `stream` cuts (default 512 MiB).
#
# Usage: pack_image.sh pack <image folder> <pieces folder>
#        pack_image.sh push <pieces folder> <registry>/<repository>:<tag>
#        pack_image.sh stream <image folder> <work folder> <registry>/<repository>:<tag>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/macos_vm_lib.sh"
source "$here/registry_lib.sh"

usage() {
  echo "usage: $0 pack <image folder> <pieces folder> | push <pieces folder> <registry>/<repository>:<tag> |" >&2
  echo "       stream <image folder> <work folder> <registry>/<repository>:<tag>" >&2
  exit 2
}

# image_tar <image folder>: writes the image's files as one tar stream.
image_tar() {
  local name arch files=() sparse=() version
  arch="$(image_arch "$1")"
  while IFS= read -r name; do
    [ -f "$1/$name" ] || vm_fail "$1 holds no $name; it is not a whole image folder"
    files+=("$name")
  done < <(image_files "$arch")
  version="$(tar --version)"
  case "$version" in *"GNU tar"*) sparse=(--sparse) ;; esac
  COPYFILE_DISABLE=1 tar ${sparse[@]+"${sparse[@]}"} -cf - -C "$1" "${files[@]}"
}

new_folder() {
  if [ -d "$1" ] && [ -n "$(ls -A "$1")" ]; then vm_fail "$1 is not empty; give a new folder for the pieces"; fi
  mkdir -p "$1"
}

need_tag() {
  case "$1" in
    *@* | *[!A-Za-z0-9._:/-]*) vm_fail "$2 takes <registry>/<repository>:<tag>, got '$1'" ;;
    */*:*) ;;
    *) vm_fail "$2 takes <registry>/<repository>:<tag>, got '$1'" ;;
  esac
}

stream() {
  local image="$1" work="$2" ref="$3" bytes="${MACOS_VM_PIECE_BYTES:-536870912}" total count digest
  need_tag "$ref" stream
  vm_need_numbers MACOS_VM_PIECE_BYTES="$bytes"
  new_folder "$work"
  get_oras "$ref"
  total="$(image_tar "$image" | wc -c | tr -d ' ')"
  count=$(((total + bytes - 1) / bytes))
  echo "macos-vm: the image is $total bytes, in $count pieces"
  image_tar "$image" |
    CIPHER_WORDS="${CIPHER[*]}" python3 "$here/image_pieces.py" stream "$work" "$ref" "$bytes" "$count"
  digest="sha256:$(sha256_of "$work/manifest.json")"
  echo "macos-vm: pushed ${ref%:*}@$digest"
  write_result digest "$digest"
}

pack() {
  local image="$1" out="$2"
  new_folder "$out"
  # GNU split hands each cut to the filter,
  # so an unencrypted piece is never on the disk. The filter names the file in $FILE.
  image_tar "$image" |
    CIPHER_WORDS="${CIPHER[*]}" SHELL=/bin/bash split -b 536870912 -a 4 --numeric-suffixes=1 --additional-suffix=.bin \
      --filter='set -o pipefail; zstd -q -3 -T0 -c | openssl enc $CIPHER_WORDS -salt -out "$FILE" && echo "macos-vm: packed ${FILE##*/}"' \
      - "$out/piece-"
  python3 "$here/image_pieces.py" seal "$out"
  du -sh "$out"
}

push() {
  local pieces="$1" ref="$2" list name layers digest work
  need_tag "$ref" push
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

case "${1:-} $#" in
  "pack 3") need_image_key; pack "$2" "$3" ;;
  "push 3") need_image_key; push "$2" "$3" ;;
  "stream 4") need_image_key; stream "$2" "$3" "$4" ;;
  *) usage ;;
esac
