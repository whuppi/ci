#!/usr/bin/env bash
# Tests: decide_hosted.sh ask_hosted.sh claim_name.sh
# Proves the hosted job's choice offline: it leaves the row only when the API
# counts a claim, and runs it for no claim, an empty answer and an error. Then
# ask_hosted.sh against a gh that answers or fails, and claim_name.sh: both
# jobs of a pair name one claim, of either kind of pair, another attempt and
# another row name another,
# a row that is no pair has no machine, and a pair with no name is refused.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# word <claims>: the first word decide_hosted.sh prints.
word() { CLAIMS="$1" bash "$here/decide_hosted.sh" | cut -f1; }
[ "$(word 1)" = leave ] || fail "one claim does not end the hosted job"
[ "$(word 2)" = leave ] || fail "two claims do not end the hosted job"
ok "a claim of this attempt: leave"
[ "$(word 0)" = run ] || fail "no claim does not run the row"
ok "no claim: run"
[ "$(word "")" = run ] || fail "an empty answer does not run the row"
[ "$(word "HTTP 502")" = run ] || fail "an error's text does not run the row"
[ "$(word "-1")" = run ] || fail "a number below 0 does not run the row"
ok "an empty answer and an error: run"

cat > "$dir/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$GH_SEEN"
[ "$GH_ANSWER" != fail ] || exit 1
echo "$GH_ANSWER"
GH
chmod +x "$dir/gh"
# ask <answer>: the run result ask_hosted.sh writes.
ask() {
  : > "$dir/result"
  GH="$dir/gh" GH_SEEN="$dir/seen" GH_ANSWER="$1" REPOSITORY=o/r RUN_ID=7 CLAIM=row-claim-1-99 RESULT_FILE="$dir/result" \
    bash "$here/ask_hosted.sh" > /dev/null || fail "ask_hosted.sh failed for the answer $1"
  sed -n 's/^run=//p' "$dir/result"
}
[ "$(ask 1)" = false ] || fail "the wrapper runs a claimed row"
grep -F 'repos/o/r/actions/runs/7/artifacts?name=row-claim-1-99' "$dir/seen" > /dev/null || fail "the wrapper asked for another claim: $(cat "$dir/seen")"
[ "$(ask 0)" = true ] || fail "the wrapper leaves a row nobody claimed"
[ "$(ask fail)" = true ] || fail "the wrapper leaves the row when the API fails"
ok "the wrapper asks for the claim by its name, and runs the row unless it is there"

# names <row> [<attempt>]: the results claim_name.sh writes, as machine|partner|claim.
names() {
  : > "$dir/result"
  INPUTS_ROW="$1" RUN_ATTEMPT="${2:-1}" RESULT_FILE="$dir/result" bash "$here/claim_name.sh" 2> /dev/null || return 1
  printf '%s|%s|%s' "$(sed -n 's/^machine=//p' "$dir/result")" "$(sed -n 's/^partner=//p' "$dir/result")" "$(sed -n 's/^claim=//p' "$dir/result")"
}
hosted="$(names '{"name":"app: Test (mac-arm64)","machine":"hosted"}')"
vm="$(names '{"name":"app: Test (mac-arm64) [VM]","machine":"vm","pair":"app: Test (mac-arm64)"}')"
[ "${hosted%%|*}" = hosted ] && [ "${vm%%|*}" = vm ] || fail "the machines are not read: $hosted and $vm"
[ "${hosted##*|}" = "${vm##*|}" ] || fail "the two jobs of a pair name two claims: $hosted and $vm"
case "${hosted##*|}" in row-claim-1-[0-9]*) ;; *) fail "the claim's name is not of the attempt: $hosted" ;; esac
ok "both jobs of a pair name one claim, of their attempt"
[ "$(printf '%s' "$vm" | cut -d'|' -f2)" = "app: Test (mac-arm64)" ] || fail "the vm job that waits does not name the hosted row: $vm"
required="$(names '{"name":"app: Test (mac-arm64)","machine":"vm-required"}')"
beside="$(names '{"name":"app: Test (mac-arm64) [hosted]","machine":"hosted","pair":"app: Test (mac-arm64)"}')"
[ "${required%%|*}" = vm-required ] && [ "${beside%%|*}" = hosted ] || fail "the machines of a required pair are not read: $required and $beside"
[ "${required##*|}" = "${beside##*|}" ] || fail "the two jobs of a required pair name two claims: $required and $beside"
[ "$(printf '%s' "$required" | cut -d'|' -f2)" = "" ] || fail "the required vm job waits for a hosted row: $required"
ok "a required vm job and its hosted job name one claim, and the vm job waits for nobody"
again="$(names '{"name":"app: Test (mac-arm64)","machine":"hosted"}' 2)"
[ "${again##*|}" != "${hosted##*|}" ] || fail "a second attempt reads the first attempt's claim"
case "${again##*|}" in row-claim-2-*) ;; *) fail "the second attempt's claim is not named for it: $again" ;; esac
ok "another attempt names another claim"
other="$(names '{"name":"app: Other (mac-arm64)","machine":"hosted"}')"
[ "${other##*|}" != "${hosted##*|}" ] || fail "two rows share a claim"
ok "another row names another claim"
[ "$(names '{"name":"app: Test (x64)"}' | cut -d'|' -f1)" = "" ] || fail "a row that is no pair has a machine"
ok "a row that is no pair has no machine"
if names '{"name":"x [VM]","machine":"vm"}' > /dev/null; then fail "a vm row with no pair is accepted"; fi
if names '{"name":"x","machine":"mac"}' > /dev/null; then fail "an unknown machine is accepted"; fi
ok "a vm row with no pair and an unknown machine are refused"

echo "decide_hosted_test: all cases pass"
