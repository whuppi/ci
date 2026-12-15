#!/usr/bin/env bash
# shellcheck shell=bash
# ────────────────────────────────────────────────────────────────────
# lock.sh — fetch the makers' tables by pin and write a package's support lock.
#
# Canonical: whuppi/ci/tool/support_matrix/lock.sh; a package's copy is taken from the tag it pins
# verbatim into each consumer's tool/support_matrix/. Edit the canonical + re-stamp —
# never a stamped copy. pr-checks fails a consumer PR whose stamped copy
# drifted.
#
# Run it from the package's root. It reads the pins from tool/versions.env
# (the environment wins), downloads through tool/fetch_verified.sh into a
# fresh folder that is removed on exit, and runs
#
#   $DART tool/support_matrix/bin/support_matrix.dart lock --flutter FILE --flutter-ref REF [--bcd FILE]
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
# Seam for the offline test (lock_test.sh); the default is what a package uses:
#   SUPPORT_LOCK_FETCH   the download script (default tool/fetch_verified.sh)
#
# Exit: 2 when FLUTTER_PLATFORMS_REF is missing or not 40 hex characters.
# ────────────────────────────────────────────────────────────────────
set -euo pipefail

if [ -f tool/versions.env ]; then
  # shellcheck source=../pins.sh
  . tool/pins.sh
  load_pins tool/versions.env
fi

fetch="${SUPPORT_LOCK_FETCH:-tool/fetch_verified.sh}"
dart="${DART:-dart}"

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
# $dart is split on purpose: it may be several words, as in the Makefile.
$dart tool/support_matrix/bin/support_matrix.dart lock \
  --flutter "$work/supported-platforms.md" --flutter-ref "$ref" \
  ${bcd[@]+"${bcd[@]}"} "$@" || status=$?
exit "$status"
