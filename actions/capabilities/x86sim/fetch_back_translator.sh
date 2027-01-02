#!/usr/bin/env bash
# Installs a pushed translator over an empty stub of the release, as a row does, compares the
# library with the one that was built and prints the line for tool/versions.env.
#
# Overrides for the offline test (translator_test.sh): X86SIM_TMP, X86SIM_PINS, X86SIM_ORAS.
#
# Usage: fetch_back_translator.sh <folder that was pushed> <registry>/<repository>@sha256:<hex>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"

[ $# -eq 2 ] || { echo "usage: $0 <folder> <reference>" >&2; exit 2; }
built="$1" ref="$2"
state="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/x86sim-back.XXXXXX")"
trap 'rm -rf "${state:?}"' EXIT
mkdir -p "$state/x86sim/appimage"
: > "$state/x86sim/appimage/libarm64jit.so"
{ cat "${X86SIM_PINS:-$CI_ROOT/tool/versions.env}"; printf 'X86SIM_TRANSLATOR="%s"\n' "$ref"; } > "$state/pins"
X86SIM_TMP="$state" X86SIM_PINS="$state/pins" bash "$here/install_translator.sh"
cmp "$built/libarm64jit.so" "$state/x86sim/appimage/libarm64jit.so" ||
  { echo "::error::x86sim: the fetched library is not the built one" >&2; exit 1; }
{ echo "The line for tool/versions.env:"; echo; echo "    X86SIM_TRANSLATOR=\"$ref\""; } | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
