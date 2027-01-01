#!/usr/bin/env bash
# Fetches an image pack_image.sh pushed, checks every piece of it, and unpacks it.
#
# In order: the manifest, by its digest and never by a tag, and its bytes are hashed
# against that digest; each layer by the digest the manifest gives, four at a time,
# hashed after its download; the seal of every piece (image_pieces.py), before any
# piece is decrypted; then decrypt, decompress and untar into the image folder. The
# image folder appears only when all of it succeeded, and its files are read only.
#
# The system of arm64 (arm64-system) is too large to wait for whole: image_pieces.py
# fetches its pieces while tar unpacks them, and checks the hash and the seal of each
# piece before that piece is decrypted. A run that broke off starts again.
#
# A piece that is already there with the right hash is not downloaded again, so a
# download that broke off goes on where it stopped; a piece is deleted once unpacked. An image folder that a run finished from the
# same digest is used as it is.
#
# Input by environment:
#   INPUTS_IMAGE           <registry>/<repository>@sha256:<64 hex digits>; empty for x64 is
#                          MACOS_VM_X64_IMAGE of tool/versions.env (MACOS_VM_PINS names
#                          another file)
#   INPUTS_ARCH            x64, arm64 or arm64-system (default x64); an image of another
#                          is refused
#   MACOS_VM_IMAGE_KEY     the key the image was packed with (required)
#   MACOS_VM_IMAGE_DIR     the image folder (default $RUNNER_TEMP/macos-vm-image);
#                          the pieces wait beside it in <folder>.pieces
#   MACOS_VM_REGISTRY_USER, MACOS_VM_REGISTRY_TOKEN
#                          the login; with no token the login oras already has is used
#
# Usage: fetch_image.sh
: "${MACOS_VM_PIECE_LIMIT:=900}"   # seconds one try of one layer may take
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/macos_vm_lib.sh"
source "$here/registry_lib.sh"

ref="${INPUTS_IMAGE:-}"
if [ -z "$ref" ] && [ "${INPUTS_ARCH:-x64}" = x64 ]; then
  ref="$(sed -n 's/^MACOS_VM_X64_IMAGE="\(.*\)"$/\1/p' "${MACOS_VM_PINS:-$here/../../../tool/versions.env}")"
fi
repository="${ref%@*}"
digest="${ref##*@}"
hex="${digest#sha256:}"
case "$ref" in
  */*@sha256:*) ;;
  *) vm_fail "the image is named by its digest, <registry>/<repository>@sha256:<64 hex digits>; got '$ref'" ;;
esac
case "$hex" in *[!0-9a-f]*) vm_fail "'$digest' is not a sha256 digest" ;; esac
[ "${#hex}" -eq 64 ] || vm_fail "'$digest' is not a sha256 digest"
case "$repository" in *[!A-Za-z0-9._:/-]*) vm_fail "'$repository' is not a registry and a repository" ;; esac
need_image_key

image="${MACOS_VM_IMAGE_DIR:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/macos-vm-image}"
pieces="$image.pieces"
if [ -f "$image/digest" ] && [ "$(cat "$image/digest")" = "$digest" ]; then
  echo "macos-vm: $image already holds this image"
  exit 0  # passes: an earlier run checked and unpacked the same digest
fi
mkdir -p "$pieces"
get_oras "$repository"

oras manifest fetch --output "$pieces/manifest.json" "$ref" > /dev/null
[ "$(sha256_of "$pieces/manifest.json")" = "$hex" ] || vm_fail "the registry's manifest does not have the digest $digest"
layers="$(python3 "$here/image_pieces.py" layers "$pieces/manifest.json")"

# fetch_layer <name> <digest>
fetch_layer() {
  local file="$pieces/$1" want="${2#sha256:}" try
  if [ -f "$file" ] && [ "$(sha256_of "$file")" = "$want" ]; then
    echo "macos-vm: kept $1"
    return 0  # passes: the whole layer is here, by its hash
  fi
  for try in 1 2 3; do
    rm -f "$file" "$file.part"
    if bounded "$MACOS_VM_PIECE_LIMIT" oras blob fetch --output "$file.part" "$repository@$2" > /dev/null &&
      [ "$(sha256_of "$file.part")" = "$want" ]; then
      mv "$file.part" "$file"
      echo "macos-vm: fetched $1"
      return 0  # passes: the layer came and has its hash
    fi
    echo "macos-vm: try $try of $1 failed, or its bytes have another hash" >&2
  done
  rm -f "$file.part"
  echo "::error::macos-vm: $1 could not be fetched with the hash the manifest gives" >&2
  return 1
}

# What is fetched before anything is unpacked: every layer, or none for the system of
# arm64, which is fed to tar as it comes.
fetch_first="$layers"
if [ "${INPUTS_ARCH:-x64}" = arm64-system ]; then fetch_first=""; fi

started=()
failed=0
wait_started() {
  local pid
  for pid in ${started[@]+"${started[@]}"}; do wait "$pid" || failed=1; done
  started=()
}
while read -r name layer; do
  [ -n "$name" ] || continue  # passes: an empty list is one empty line, with nothing to fetch
  fetch_layer "$name" "$layer" &
  started+=("$!")
  if [ "${#started[@]}" -eq 4 ]; then wait_started; fi
done <<< "$fetch_first"
wait_started
[ "$failed" -eq 0 ] || vm_fail "not every piece of the image came; what came is kept in $pieces for the next run"

rm -rf "${image:?}" "$image.part"
mkdir -p "$image.part"
unpack() {
  if [ "${INPUTS_ARCH:-x64}" = arm64-system ]; then
    MACOS_VM_PIECE_LIMIT="$MACOS_VM_PIECE_LIMIT" CIPHER_WORDS="${CIPHER[*]}" \
      python3 "$here/image_pieces.py" feed "$pieces" "$repository" "$pieces/manifest.json" || return 1
    return 0  # passes: every piece was fetched, checked and fed to tar
  fi
  python3 "$here/image_pieces.py" check "$pieces" || return 1
  local name names
  names="$(python3 "$here/image_pieces.py" names "$pieces")" || return 1
  while IFS= read -r name; do
    decrypt_from "$pieces/$name" | zstd -q -d -c || return 1
    # The disk does not hold a large image twice, so a piece goes once it is unpacked.
    rm -f "$pieces/$name"
  done <<< "$names"
}
unpack | tar -xf - -C "$image.part" || vm_fail "the image could not be decrypted and unpacked"
arch="$(image_arch "$image.part")"
[ "$arch" = "${INPUTS_ARCH:-x64}" ] || vm_fail "the image is for $arch, and ${INPUTS_ARCH:-x64} was asked for"
while IFS= read -r name; do
  [ -f "$image.part/$name" ] || vm_fail "the image holds no $name"
  chmod a-w "$image.part/$name"
done < <(image_files "$arch")
printf '%s\n' "$digest" > "$image.part/digest"
mv "$image.part" "$image"
rm -rf "${pieces:?}"
echo "macos-vm: the image is in $image"
