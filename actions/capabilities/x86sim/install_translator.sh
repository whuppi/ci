#!/usr/bin/env bash
# Puts the pinned translator library over x86Sim's own in the unpacked release.
#
# x86Sim's translator, libarm64jit.so, is the part that slows and stops a long page: we carry
# changes to it on whuppi/x86sim and whuppi/dynarmic, build it once (build_translator.sh, run
# by .github/workflows/x86sim-translator.yml) and pin the published archive's digest as
# X86SIM_TRANSLATOR in tool/versions.env. With no digest pinned, x86Sim's own library runs and
# this says so. A row builds nothing.
#
# In order: the manifest by its digest, its bytes hashed against it; its one layer by the
# digest the manifest gives, hashed after the download; the archive unpacked into a folder of
# its own, which holds the library, the x86Sim version it was built for, SOURCES.txt and the
# licences; that version against the pinned X86SIM_VERSION, since a library of one version in
# another's release is a guess; then the library over the release's own.
#
# Before x86Sim's first command (install_x86sim.sh calls this right after unpacking). Without
# root x86Sim does not run the library of its release: the first command copies the release's
# Darling tree to data/app/<version>/darling, once, and the phones run that copy. Replaced
# before that command, the release's file is the only one there is. A copy that already
# stands, which a restored state folder brings, is never made again, so it is refused before
# anything is fetched.
# Its checksum goes to translator.sha256 in the state folder, which check_translator.sh
# compares with what the running processes have mapped.
#
# Overrides for the offline test (install_translator_test.sh); each default is what a runner
# uses:
#   X86SIM_TMP       the folder of the state folder (default RUNNER_TEMP)
#   X86SIM_PINS      the file of pins (default tool/versions.env)
#   X86SIM_ORAS      the oras to run, which is then neither installed nor logged in
#
# Usage: install_translator.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/x86sim_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/../macos-vm/registry_lib.sh"
CI_ROOT="$(ci_root)"
# The file of pins is the repository's own, or a test's.
# shellcheck source=/dev/null
source "${X86SIM_PINS:-$CI_ROOT/tool/versions.env}"
export BOUNDED_SUBJECT=x86sim

die() {
  echo "::error::x86sim: $*" >&2
  exit 1
}

ref="${X86SIM_TRANSLATOR:-}"
if [ -z "$ref" ]; then
  echo "x86sim: no translator is pinned, so x86Sim's own runs"
  exit 0  # passes: nothing is pinned yet
fi
[[ "$ref" =~ ^[A-Za-z0-9._:/-]+@sha256:[0-9a-f]{64}$ ]] ||
  die "X86SIM_TRANSLATOR is <registry>/<repository>@sha256:<64 hex digits>; got '$ref'"
repository="${ref%@*}"

state="${X86SIM_TMP:-${RUNNER_TEMP:?}}/x86sim"
[ -d "$state/appimage" ] || die "x86Sim is not unpacked in $state; install_x86sim.sh did not run"
work="$state/translator"
stands="$(find "$state" \( -path "$state/appimage" -o -path "$work" \) -prune -o -type f -name libarm64jit.so -print | sed -n 1p)"
[ -z "$stands" ] ||
  die "a copy of the translator already stands at $stands: x86Sim does not copy its release again, so the phones would run that one. Start from an empty $state"
rm -rf "${work:?}" "${work:?}.fetch"
mkdir -p "$work" "$work.fetch"

oras_cmd="${X86SIM_ORAS:-}"
if [ -z "$oras_cmd" ]; then
  get_oras "$repository"
  oras_cmd=oras
fi

bounded "$X86SIM_TRANSLATOR_LIMIT" "$oras_cmd" manifest fetch --output "$work.fetch/manifest.json" "$ref" > /dev/null ||
  die "the translator's manifest could not be fetched"
[ "sha256:$(sha256_of "$work.fetch/manifest.json")" = "${ref##*@}" ] ||
  die "the registry's manifest does not have the digest ${ref##*@}"
layer="$(jq -r 'select(.artifactType == "application/vnd.whuppi.x86sim-translator.v1" and (.layers | length) == 1) | .layers[0].digest' "$work.fetch/manifest.json")"
[[ "$layer" =~ ^sha256:[0-9a-f]{64}$ ]] || die "the manifest is no translator archive of one layer"
bounded "$X86SIM_TRANSLATOR_LIMIT" "$oras_cmd" blob fetch --output "$work.fetch/translator.tar.gz" "$repository@$layer" > /dev/null ||
  die "the translator's archive could not be fetched"
[ "sha256:$(sha256_of "$work.fetch/translator.tar.gz")" = "$layer" ] || die "the translator's archive does not have the digest $layer"
tar -C "$work" --no-same-owner -xzf "$work.fetch/translator.tar.gz" || die "the translator's archive did not unpack"
rm -rf "${work:?}.fetch"

for file in libarm64jit.so x86sim-version SOURCES.txt; do
  [ -f "$work/$file" ] || die "the translator's archive holds no $file"
done
[ -d "$work/licenses" ] || die "the translator's archive holds no licenses folder"
built_for="$(cat "$work/x86sim-version")"
[ "$built_for" = "${X86SIM_VERSION:-}" ] ||
  die "the translator was built for x86Sim $built_for, and ${X86SIM_VERSION:-none} is pinned; publish it again (docs/UPDATING.md)"

found=0
while IFS= read -r file; do
  was="$(sha256_of "$file")"
  cp "$work/libarm64jit.so" "$file"
  echo "x86sim: it replaces ${was:0:16}"
  echo "x86sim: our translator is in $file"
  found=$((found + 1))
done < <(find "$state/appimage" -type f -name libarm64jit.so)
[ "$found" -gt 0 ] || die "the release holds no libarm64jit.so to replace"
sha256_of "$work/libarm64jit.so" > "$state/translator.sha256"
echo "x86sim: translator $(cat "$state/translator.sha256") from $ref"
sed 's/^/x86sim:   /' "$work/SOURCES.txt"
