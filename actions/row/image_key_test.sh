#!/usr/bin/env bash
# Tests: actions/row/action.yml
# Proves the image key reaches the row's setup alone: actions/row gives it from
# its input to row-setup's step, no other step holds it, and this repository's
# rows hand it as that input, never as the env of a step that runs the row.
# Run by `make test-tools`. Needs yq.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# holders <file> <yq list of steps>: the uses of every step that holds the key in env.
holders() {
  yq -r "$2 | select(.env.MACOS_VM_IMAGE_KEY != null) | .uses // .name" "$1"
}

held="$(holders "$here/action.yml" '.runs.steps[]')"
[ "$held" = "whuppi/ci/actions/row-setup@main" ] || fail "the steps of actions/row that hold the key: ${held:-none}"
[ "$(yq -r '.runs.steps[] | select(.id == "setup") | .env.MACOS_VM_IMAGE_KEY' "$here/action.yml")" = '${{ inputs.image-key }}' ] ||
  fail "row-setup does not get the key from the input"
ok "actions/row gives the key to row-setup alone"

held="$(holders "$root/.github/row-steps.yml" '.[]')"
[ -z "$held" ] || fail "a step of .github/row-steps.yml holds the key in env: $held"
yq -r '.[] | select(.uses == "./ci/actions/row") | .with."image-key"' "$root/.github/row-steps.yml" | grep -F 'secrets.MACOS_VM_IMAGE_KEY' > /dev/null ||
  fail "the rows of this repository do not hand the key as image-key"
ok "the rows of this repository hand it as the input"
echo "image_key_test: all cases pass"
