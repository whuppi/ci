#!/usr/bin/env bash
# Names the artifact that holds the pictures of a row's phone when the row fails.
#
# The name is `phone-screens-` and the row's name, with a hyphen for each
# character GitHub refuses in an artifact's name (" : < > | * ? \ / and the line
# ends). A row with no name gives its make target. Two rows of a run must not
# share an artifact, since the upload replaces one of the same name: when the
# name is not the row's own, unchanged, a checksum of the whole row follows it.
# The same row gets the same name in a second attempt.
#
# A row that is no JSON object is named by its checksum alone, and not refused
# here: actions/row-setup refuses it next, and says why.
#
# Env: INPUTS_ROW, the row as JSON. The result is `name`, written to the file
# RESULT_FILE names.
# Usage: artifact_name.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

row="${INPUTS_ROW:-}"
# field <key>: the row's value as text, empty when there is none.
field() {
  jq -j --arg k "$1" 'if type == "object" then (.[$k] // "" | tostring) else "" end' <<< "$row" 2>/dev/null || true
}

name="$(field name)"
label="${name:-$(field make)}"
label="${label:-row}"
safe="$(printf '%s' "$label" | tr '":<>|*?\\/\r\n' '-')"
if [ "$safe" != "$name" ]; then
  safe="$safe-$(printf '%s' "$row" | cksum | cut -d' ' -f1)"
fi
write_result name "phone-screens-$safe"
