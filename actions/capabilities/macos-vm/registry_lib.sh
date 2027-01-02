# shellcheck shell=bash
# The functions pack_image.sh and fetch_image.sh share: the key's check, the cipher,
# a file's sha256, and an oras that is installed and logged in.
#
# Source it after macos_vm_lib.sh.
#
#   CIPHER                  the words of openssl enc; the key comes from the environment
#   decrypt_from <file>     prints the file decrypted
#   need_image_key          ends the script when MACOS_VM_IMAGE_KEY is missing or short
#   sha256_of <file>        prints the file's sha256
#   get_oras <reference>    installs the pinned oras and logs in to the reference's
#                           registry when MACOS_VM_REGISTRY_TOKEN is set
#
# Override for the offline tests: MACOS_VM_ORAS_DIR, where the pinned oras is (default
# /opt/oras).

registry_lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CIPHER=(-aes-256-cbc -pbkdf2 -iter 600000 -md sha256 -pass env:MACOS_VM_IMAGE_KEY)

decrypt_from() {
  openssl enc -d "${CIPHER[@]}" -in "$1"
}

need_image_key() {
  [ -n "${MACOS_VM_IMAGE_KEY:-}" ] ||
    vm_fail "MACOS_VM_IMAGE_KEY is not set: the image is encrypted, and its key comes from this environment variable only; give the organization secret to this repository and pass it to actions/row as image-key (docs/ARCHITECTURE.md, \"A stranger's rows that need the key\")"
  [ "${#MACOS_VM_IMAGE_KEY}" -ge 32 ] || vm_fail "MACOS_VM_IMAGE_KEY is shorter than 32 characters"
  export MACOS_VM_IMAGE_KEY
}

sha256_of() {
  openssl dgst -sha256 -r "$1" | cut -d' ' -f1
}

get_oras() {
  RUNNER_TEMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}" RESULT_FILE="" bash "$registry_lib_dir/../registry-cache/install_oras.sh"
  PATH="${MACOS_VM_ORAS_DIR:-/opt/oras}:$PATH"
  [ -n "${MACOS_VM_REGISTRY_TOKEN:-}" ] || return 0  # passes: with no token, the registry decides whether the login oras has is enough
  printf '%s' "$MACOS_VM_REGISTRY_TOKEN" |
    oras login "${1%%/*}" --username "${MACOS_VM_REGISTRY_USER:-token}" --password-stdin > /dev/null
}
