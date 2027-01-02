#!/usr/bin/env bash
# Packs the folder build_translator.sh made into one archive and pushes it, plain: it holds
# nothing of Apple's. The digest it prints is the only name install_translator.sh takes.
#
# Input by environment:
#   MACOS_VM_REGISTRY_USER, MACOS_VM_REGISTRY_TOKEN
#                 the login; with no token the login oras already has is used
#   RESULT_FILE   when set, a file that gets digest=<sha256:…>
#   X86SIM_ORAS   the oras to run, for the offline test (push_translator_test.sh)
#
# Usage: push_translator.sh <folder> <registry>/<repository>:<tag>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/x86sim_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/../macos-vm/registry_lib.sh"
export BOUNDED_SUBJECT=x86sim

die() {
  echo "::error::x86sim: $*" >&2
  exit 1
}

[ $# -eq 2 ] || { echo "usage: $0 <folder> <registry>/<repository>:<tag>" >&2; exit 2; }
folder="$1" ref="$2"
for file in libarm64jit.so x86sim-version SOURCES.txt licenses; do
  [ -e "$folder/$file" ] || die "$folder holds no $file, so it is no translator folder"
done

oras_cmd="${X86SIM_ORAS:-}"
if [ -z "$oras_cmd" ]; then
  get_oras "$ref"
  oras_cmd=oras
fi
work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/x86sim-push.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT
tar -C "$folder" -czf "$work/translator.tar.gz" libarm64jit.so x86sim-version SOURCES.txt licenses
# The archive is named from inside its folder, so its layer carries no path of this runner.
push() {
  cd "$work" && "$oras_cmd" push --artifact-type application/vnd.whuppi.x86sim-translator.v1 \
    --export-manifest manifest.json "$ref" translator.tar.gz:application/vnd.oci.image.layer.v1.tar+gzip
}
bounded "$X86SIM_TRANSLATOR_LIMIT" push || die "the translator could not be pushed"
digest="sha256:$(sha256_of "$work/manifest.json")"
echo "x86sim: pushed ${ref%:*}@$digest"
write_result digest "$digest"
