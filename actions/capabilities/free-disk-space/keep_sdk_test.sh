#!/usr/bin/env bash
# Tests: actions/capabilities/free-disk-space/action.yml
# A row that reclaims the disk and boots an Android phone keeps the Android SDK the
# phone starts from: row-setup says so, and the action hands it to the reclaim.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
fail() { echo "keep_sdk_test: $*" >&2; exit 1; }

given="$(yq -r '.runs.steps[] | select(.uses // "" | test("free-disk-space@")) | .with."keep-android-sdk"' "$here/../../row-setup/action.yml")"
[ "$given" = '${{ steps.row.outputs.android-emulator == '\''true'\'' }}' ] || fail "row-setup does not say when the SDK is needed: $given"
taken="$(yq -r '.runs.steps[] | select(.uses != null) | .with.android' "$here/action.yml")"
[ "$taken" = '${{ inputs.keep-android-sdk != '\''true'\'' }}' ] || fail "the reclaim is not told to keep the SDK: $taken"
[ "$(yq -r '.inputs."keep-android-sdk".default' "$here/action.yml")" = false ] || fail "a direct call no longer reclaims the SDK"

echo "keep_sdk_test: all cases pass"
