#!/usr/bin/env bash
# shellcheck shell=bash
# ────────────────────────────────────────────────────────────────────
# lock.sh — fetch the makers' tables by pin and write a package's support lock.
#
# A package runs it through tool/ci_tool.sh at the release its workflows pin
# (docs/ARCHITECTURE.md). Edit it here, in whuppi/ci: a package holds no copy of it.
#
# Run it from the package's root. It reads the pins from the package's
# tool/versions.env (the environment wins), downloads through whuppi/ci's own
# fetch_verified.sh into a fresh folder that is removed on exit, and runs
#
#   bash tool/support_matrix/support.sh lock --flutter FILE --flutter-ref REF [--bcd FILE]
#
# with every argument of its own added at the end (so `--model PATH` works).
# The exit code is the tool's.
#
# Pins:
#   FLUTTER_PLATFORMS_REF      a full commit id of flutter/website (required)
#   FLUTTER_PLATFORMS_SHA256   the sha256 of that commit's
#                              sites/docs/src/content/reference/supported-platforms.md
#   MDN_BCD_VERSION            the version of the npm package
#                              @mdn/browser-compat-data; when set, its tarball
#                              is fetched and package/data.json is passed as --bcd
#   MDN_BCD_SHA256             the sha256 of that tarball
#
# Env:
#   DART   the SDK command, one or more words (default dart)
#
# Env, for the package's own pins and the offline test (lock_test.sh); the default
# is what a package uses:
#   SUPPORT_LOCK_PINS    the pins file (default tool/versions.env of the folder run in)
#   SUPPORT_LOCK_FETCH   the download script (default: whuppi/ci's tool/fetch_verified.sh)
#
# Exit: 2 when FLUTTER_PLATFORMS_REF is missing or not 40 hex characters.
# ────────────────────────────────────────────────────────────────────
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../pins.sh
. "$here/../pins.sh"
pins="${SUPPORT_LOCK_PINS:-$PWD/tool/versions.env}"
if [ -f "$pins" ]; then
  load_pins "$pins"
fi

fetch="${SUPPORT_LOCK_FETCH:-$here/../fetch_verified.sh}"

ref="${FLUTTER_PLATFORMS_REF:-}"
if [ -z "$ref" ]; then
  echo "lock: FLUTTER_PLATFORMS_REF is not set (tool/versions.env or the environment)" >&2
  exit 2
fi
if ! [[ "$ref" =~ ^[0-9a-f]{40}$ ]]; then
  echo "lock: FLUTTER_PLATFORMS_REF is not a full commit id (40 hex characters): $ref" >&2
  exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT

bash "$fetch" \
  "https://raw.githubusercontent.com/flutter/website/$ref/sites/docs/src/content/reference/supported-platforms.md" \
  "${FLUTTER_PLATFORMS_SHA256:-}" "$work/supported-platforms.md"

bcd=()
if [ -n "${MDN_BCD_VERSION:-}" ]; then
  bash "$fetch" \
    "https://registry.npmjs.org/@mdn/browser-compat-data/-/browser-compat-data-$MDN_BCD_VERSION.tgz" \
    "${MDN_BCD_SHA256:-}" "$work/bcd.tgz"
  mkdir "$work/bcd"
  tar -xzf "$work/bcd.tgz" -C "$work/bcd" package/data.json
  bcd=(--bcd "$work/bcd/package/data.json")
fi

status=0
bash "$here/support.sh" lock \
  --flutter "$work/supported-platforms.md" --flutter-ref "$ref" \
  ${bcd[@]+"${bcd[@]}"} "$@" || status=$?
exit "$status"
