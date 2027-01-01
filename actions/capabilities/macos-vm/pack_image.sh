#!/usr/bin/env bash
# Packs an image folder into pieces, and pushes such pieces to a registry when it is
# called with `push`. Packing uploads nothing.
#
# There are two kinds of archive, and the image's arch decides which:
#   x64    holds a copy of macOS, so it is encrypted. Packing or pushing it without the key
#          is an error.
#   arm64  holds the emulator alone, nothing of Apple's, so it is published plain, with the
#          licences of what it holds (licenses/) and where its sources are (SOURCES.txt),
#          which build_arm64_emulator.sh puts there. It needs no key.
# The archive says which it is: the type of the pushed manifest, and `plain` beside each
# piece in index.txt. fetch_image.sh takes an arm64 archive only plain, and an x64 one only
# encrypted.
#
#   pack   tars the files build_image.sh or build_arm64_emulator.sh made, cuts the stream
#          every 512 MiB and compresses each piece (zstd). An x64 piece is then encrypted
#          (openssl, AES-256 with a key derived by PBKDF2) and the set sealed
#          (image_pieces.py), so the pieces folder then holds piece-0001.bin and on, and
#          index.txt, and the image cannot be read from it without the key.
#   push   pushes the folder as the layers of one manifest and prints the manifest's
#          digest, the only name fetch_image.sh takes. Before an encrypted push every seal
#          is checked, and a folder that holds anything but sealed, encrypted pieces is
#          refused. Before a plain push the pieces are read through: a folder whose archive
#          holds anything but the arm64 emulator's files, its licences and SOURCES.txt is
#          refused, so a plain archive cannot take macOS with it. A push that broke off is
#          run again: the registry keeps the layers it already has.
#
# The key is MACOS_VM_IMAGE_KEY in the environment, 32 characters or more. It is never an
# argument of a command and is never printed.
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
  local image="$1" out="$2" name arch filter files=() names=()
  arch="$(image_arch "$image")"
  while IFS= read -r name; do
    [ -f "$image/$name" ] || vm_fail "$image holds no $name; build_image.sh makes the image folder"
    files+=("$name")
  done < <(image_files "$arch")
  if [ "$arch" = arm64 ]; then
    if [ ! -f "$image/SOURCES.txt" ] || [ ! -d "$image/licenses" ]; then
      vm_fail "$image holds no SOURCES.txt or no licenses folder, which a plain archive carries; build_arm64_emulator.sh makes them"
    fi
    files+=(SOURCES.txt licenses)
    filter='set -o pipefail; zstd -q -3 -T0 -c > "$FILE" && echo "macos-vm: packed ${FILE##*/}"'
  else
    need_image_key
    filter='set -o pipefail; zstd -q -3 -T0 -c | openssl enc $CIPHER_WORDS -salt -out "$FILE" && echo "macos-vm: packed ${FILE##*/}"'
  fi
  if [ -d "$out" ] && [ -n "$(ls -A "$out")" ]; then vm_fail "$out is not empty; give a new folder for the pieces"; fi
  mkdir -p "$out"
  # GNU split hands each cut to the filter,
  # so an unencrypted piece of an x64 image is never on the disk. The filter names the file in $FILE.
  tar -cf - -C "$image" "${files[@]}" |
    CIPHER_WORDS="${CIPHER[*]}" SHELL=/bin/bash split -b 536870912 -a 4 --numeric-suffixes=1 --additional-suffix=.bin \
      --filter="$filter" - "$out/piece-"
  if [ "$arch" = arm64 ]; then
    while IFS= read -r name; do names+=("$name"); done < <(cd "$out" && printf '%s\n' piece-*.bin | sort)
    {
      printf 'format 1\nid %s\npieces %s\n' "$(openssl rand -hex 16)" "${#names[@]}"
      for name in "${names[@]}"; do printf '%s plain\n' "$name"; done
    } > "$out/index.txt"
  else
    python3 "$here/image_pieces.py" seal "$out"
  fi
  du -sh "$out"
}

# check_plain <pieces folder> <names>: the pieces hold nothing but the emulator and its papers.
check_plain() {
  local pieces="$1" list="$2" name entry held
  while IFS= read -r name; do
    [ "$(head -c 4 "$pieces/$name" | od -An -tx1 | tr -d ' \n')" = 28b52ffd ] || vm_fail "$name is not a compressed piece; nothing was pushed"
  done <<< "$list"
  stream() { while IFS= read -r name; do zstd -q -d -c "$pieces/$name" || return 1; done <<< "$list"; }
  held="$(stream | tar -tf -)" || vm_fail "the pieces are not a tar archive; nothing was pushed"
  while IFS= read -r entry; do
    case "$entry" in
      arch | qemu-system-aarch64 | rootstock.bin | ambrosia.bin | Config.cpio | packages.txt | SOURCES.txt | licenses/ | licenses/*) ;;
      *) vm_fail "a plain archive holds the emulator and its licences alone, and this one holds '$entry'; nothing was pushed" ;;
    esac
  done <<< "$held"
  [ "$(stream | tar -xOf - arch)" = arm64 ] || vm_fail "only an arm64 archive is published plain; nothing was pushed"
}

# check_encrypted <pieces folder> <names>: every piece is encrypted and has its seal.
check_encrypted() {
  local pieces="$1" list="$2" name
  need_image_key
  while IFS= read -r name; do
    # openssl starts every file it encrypted with this word.
    [ "$(head -c 8 "$pieces/$name" | tr -d '\0')" = Salted__ ] || vm_fail "$name is not encrypted; nothing was pushed"
  done <<< "$list"
  python3 "$here/image_pieces.py" check "$pieces"
}

push() {
  local pieces="$1" ref="$2" list name layers digest work type=application/vnd.whuppi.macos-vm.v1
  case "$ref" in
    *@* | *[!A-Za-z0-9._:/-]*) vm_fail "push takes <registry>/<repository>:<tag>, got '$ref'" ;;
    */*:*) ;;
    *) vm_fail "push takes <registry>/<repository>:<tag>, got '$ref'" ;;
  esac
  list="$(python3 "$here/image_pieces.py" names "$pieces")"
  [ "$(ls -A "$pieces" | sort)" = "$(printf 'index.txt\n%s\n' "$list" | sort)" ] ||
    vm_fail "$pieces holds something other than index.txt and the pieces it lists; nothing was pushed"
  # A plain index says `plain` beside every piece; any other is an encrypted one.
  if awk 'NR > 3 && $2 != "plain" { other = 1 } END { exit other }' "$pieces/index.txt"; then
    type=application/vnd.whuppi.macos-vm.plain.v1
    check_plain "$pieces" "$list"
  else
    check_encrypted "$pieces" "$list"
  fi
  layers=(index.txt:text/plain)
  while IFS= read -r name; do layers+=("$name:application/octet-stream"); done <<< "$list"
  get_oras "$ref"
  work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/macos-vm-push.XXXXXX")"
  (cd "$pieces" && oras push --artifact-type "$type" \
    --export-manifest "$work/manifest.json" "$ref" "${layers[@]}")
  digest="sha256:$(sha256_of "$work/manifest.json")"
  rm -rf "${work:?}"
  echo "macos-vm: pushed ${ref%:*}@$digest"
  write_result digest "$digest"
}

[ $# -eq 3 ] || usage
case "$1" in
  pack) pack "$2" "$3" ;;
  push) push "$2" "$3" ;;
  *) usage ;;
esac
