#!/usr/bin/env bash
# Tests: artifact_name.sh
# Proves the name of a row's artifact offline: a legal name is kept as it is; a
# refused character becomes a hyphen; a row with no name gives its make target;
# two rows whose names would fall together do not share one, and the same row
# gets the same name each time; a row that is no JSON object still gets a name.
# And the wiring of actions/row/action.yml: the upload is its last step, runs on
# a failure, and takes the pictures the phones' reports write.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# name_of <row>: the name the script writes for the row.
name_of() {
  : > "$dir/result"
  INPUTS_ROW="$1" RESULT_FILE="$dir/result" bash "$here/artifact_name.sh" || fail "the script failed for: $1"
  [ "$(wc -l < "$dir/result" | tr -d ' ')" = 1 ] || fail "not one line for: $1: $(cat "$dir/result")"
  sed -n 's/^name=//p' "$dir/result"
}
# legal <name>: GitHub takes it.
legal() {
  [ -n "$1" ] || fail "an empty name"
  if printf '%s' "$1" | grep '[":<>|*?\\/]' > /dev/null; then fail "GitHub refuses the name $1"; fi
}

got="$(name_of '{"name":"Web Firefox (ubuntu-x64)","make":"test-web"}')"
[ "$got" = "phone-screens-Web Firefox (ubuntu-x64)" ] || fail "a legal name was changed: $got"
ok "a legal name is kept as it is"

got="$(name_of '{"name":"a\"b:c<d>e|f*g?h\\i/j\r\nk","make":"test-web"}')"
legal "$got"
case "$got" in "phone-screens-a-b-c-d-e-f-g-h-i-j--k-"[0-9]*) ;; *) fail "the refused characters are not hyphens: $got" ;; esac
ok "each character GitHub refuses is a hyphen"

one="$(name_of '{"name":"pkg: Web","make":"test-web"}')"
two="$(name_of '{"name":"pkg/ Web","make":"test-web"}')"
[ "$one" != "$two" ] || fail "two rows share the artifact $one"
[ "$one" = "$(name_of '{"name":"pkg: Web","make":"test-web"}')" ] || fail "a second attempt of a row gets another name"
ok "two rows whose names fall together get two artifacts, and one row always the same"

one="$(name_of '{"make":"test-web","args":"BROWSER=firefox"}')"
two="$(name_of '{"make":"test-web","args":"BROWSER=chrome"}')"
case "$one" in phone-screens-test-web-[0-9]*) ;; *) fail "a row with no name does not give its make target: $one" ;; esac
[ "$one" != "$two" ] || fail "two rows with no name share the artifact $one"
ok "a row with no name gives its make target, and two of them do not share one"

for row in '' 'no json' '[]' '{}'; do legal "$(name_of "$row")"; done
ok "a row that names nothing still gets a legal name"

# The pictures the reports write are the ones the action uploads.
upload="$(yq '.runs.steps[] | select(.name == "Keep the phone'"'"'s pictures and adb'"'"'s log")' "$here/action.yml")"
[ "$(yq '.if' <<< "$upload")" = "failure()" ] || fail "the step that keeps the pictures does not run on a failure alone"
[ "$(yq '.with.name' <<< "$upload")" = '${{ steps.screens.outputs.name }}' ] || fail "the upload does not take the name of this script"
paths="$(yq '.with.path' <<< "$upload")"
for script in android-emulator/browser_page.sh ios-simulator/prove_safari_page.sh; do
  written="$(grep -oE 'test-results/[a-z-]+-(page|screen)' "$root/actions/capabilities/$script" | sort -u)"
  [ -n "$written" ] || fail "$script writes no picture"
  for picture in $written; do
    rm -rf "${dir:?}/test-results"
    mkdir "$dir/test-results"
    touch "$dir/$picture.png"
    taken="$(cd "$dir" && for pattern in $paths; do compgen -G "$pattern" || true; done)"
    [ -n "$taken" ] || fail "$script writes $picture, which actions/row does not upload"
  done
done
log="$(sed -n 's/^adb_log_copy=//p' "$root/actions/capabilities/android-emulator/adb_log.sh")"
[ -n "$log" ] || fail "adb_log.sh names no copy of the adb server's log"
grep -Fx -- "$log" <<< "$paths" > /dev/null || fail "adb_log.sh writes $log, which actions/row does not upload"
for half in row-setup row-run; do
  used="$(HALF="whuppi/ci/actions/$half@main" yq '.runs.steps[] | select(.uses == env(HALF)) | .env.ROW_SCREENS_ARTIFACT' "$here/action.yml")"
  [ "$used" = '${{ steps.screens.outputs.name }}' ] || fail "actions/$half is not told the artifact's name"
done
ok "a failed row uploads every picture the phones' reports write, under this name"

echo "artifact_name_test: all cases pass"
