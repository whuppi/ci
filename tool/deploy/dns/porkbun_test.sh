#!/usr/bin/env bash
# Tests: porkbun.sh
# Proves porkbun.sh offline with a stub curl on PATH. Covers:
#   the arguments are checked: the contract, a name that is not a subdomain, a type not accepted, a missing keys file
#   a record is deleted then created, and the keys go in a body file, never on the command line
#   a status other than SUCCESS fails and prints the response
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
adapter="$here/porkbun.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

stubs="$work/bin"
mkdir -p "$stubs"
cat > "$stubs/curl" <<'STUB'
#!/usr/bin/env bash
echo "curl $*" >> "$STUB_LOG"
out=""
while [ $# -gt 0 ]; do
  [ "$1" = -o ] && out="$2"
  shift
done
[ -n "$out" ] && echo "{\"status\":\"$STUB_STATUS\"}" > "$out"
exit 0
STUB
chmod +x "$stubs/curl"

keys="$work/secrets.json"
printf '%s\n' '{"porkbun":{"apikey":"pk-test","secretapikey":"sk-test"}}' > "$keys"

run() {  # keys-file status args...: runs the adapter, sets rc, out and log
  local kf="$1" status="$2"
  shift 2
  : > "$work/log"
  set +e
  out="$(PATH="$stubs:$PATH" STUB_LOG="$work/log" STUB_STATUS="$status" DEPLOY_SECRETS_FILE="$kf" bash "$adapter" "$@" 2>&1)"
  rc=$?
  set -e
}

run "$keys" SUCCESS upsert
[ "$rc" -eq 2 ] || fail "no arguments: expected exit 2, got $rc"
ok "without the contract's arguments it refuses"

run "$keys" SUCCESS upsert app A 203.0.113.7
[ "$rc" -eq 2 ] || fail "a bare name: expected exit 2, got $rc: $out"
case "$out" in *"must be a subdomain"*) ;; *) fail "a bare name: $out" ;; esac
ok "a name that is not a subdomain refuses"

run "$keys" SUCCESS upsert app.example.test MX 203.0.113.7
[ "$rc" -eq 2 ] || fail "a type: expected exit 2, got $rc"
ok "a record type that is not accepted refuses"

run "$work/absent.json" SUCCESS upsert app.example.test A 203.0.113.7
[ "$rc" -eq 2 ] || fail "no keys file: expected exit 2, got $rc"
case "$out" in *"DEPLOY_SECRETS_FILE is not a file"*) ;; *) fail "no keys file: $out" ;; esac
ok "a missing secrets file refuses"

printf '%s\n' '{"porkbun":{"apikey":"pk-test"}}' > "$work/partial.json"
run "$work/partial.json" SUCCESS upsert app.example.test A 203.0.113.7
[ "$rc" -eq 2 ] || fail "a missing key: expected exit 2, got $rc"
case "$out" in *"porkbun.secretapikey must be set"*) ;; *) fail "a missing key: $out" ;; esac
ok "a missing key refuses"

run "$keys" SUCCESS upsert app.example.test A 203.0.113.7
[ "$rc" -eq 0 ] || fail "success: rc $rc: $out"
[ "$(grep -c '^curl ' "$work/log")" -eq 2 ] || fail "success: expected two calls: $(cat "$work/log")"
grep -q 'deleteByNameType/example.test/A/app' "$work/log" || fail "success: the old record is not deleted"
grep -q 'dns/create/example.test' "$work/log" || fail "success: the record is not created"
! grep -q -E 'pk-test|sk-test' "$work/log" || fail "success: a key reached the command line"
ok "a record is deleted, then created, and the keys stay off the command line"

run "$keys" ERROR upsert app.example.test A 203.0.113.7
[ "$rc" -eq 1 ] || fail "a rejected create: expected exit 1, got $rc"
case "$out" in *"the record was not created"*"ERROR"*) ;; *) fail "a rejected create: $out" ;; esac
ok "a status other than SUCCESS fails and prints the response"

echo "porkbun_test: all cases pass"
