#!/usr/bin/env bash
# Tests: tool/secrets/secrets.sh
# Proves the commands of tool/secrets with the local-file vault and the stub gh:
# check, upload, materialise, drift, rm, the absence of dump, and the bound on a gh
# call. The harness is secrets_harness.sh. Run by `make test-tools`.
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=secrets_harness.sh
. "$here/secrets_harness.sh"

# --- check and upload -------------------------------------------------------

mkrepo
reset_state
fill dev
run check
expect_fail "check half filled"
expect_text "check half filled" "missing: prod/APP_TOKEN"
ok "check fails and names the missing key of the other environment"

reset_state
fill dev
rm -f "$work/gh"/*
: > "$work/gh.log"
run upload all
expect_fail "upload with prod missing"
expect_text "upload with prod missing" "nothing uploaded"
[ -z "$(find "$work/gh" -type f)" ] || fail "upload wrote the store though a name was missing"
if grep -qF "secret set" "$work/gh.log"; then fail "upload called the store though a name was missing"; fi
ok "upload refuses a missing name and writes nothing to the store"

reset_state
fill dev
fill prod
run check
expect_ok "check full"
expect_text "check full" "ok: 4 names in 2 scope(s)"
run upload all
expect_ok "upload all"
[ "$(find "$work/gh" -type f | wc -l | tr -d ' ')" = "8" ] || fail "upload did not write 8 secrets"
ok "check passes when every name is in both environments, and upload writes all of them"

# --- materialise ------------------------------------------------------------

reset_state
fill dev
fill prod
run materialise dev "$work/out"
expect_ok "materialise"
env_file="$work/out/.env"
json_file="$work/out/secrets.json"
grep -qF "APP_TOKEN=dev-APP_TOKEN" "$env_file" || fail ".env lacks APP_TOKEN: $(cat "$env_file")"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d=={"server":{"ip":"dev-SERVER_IP"},"app":{"domain":"dev-APP_DOMAIN"}} else 1)' "$json_file" || fail "secrets.json shape: $(cat "$json_file")"
for f in "$env_file" "$json_file"; do
  m=$(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$f")
  [ "$m" = "0o600" ] || fail "$f mode $m"
done
ok "materialise writes the .env and the nested JSON in their declared shapes, mode 600"

printf 'p@ss word' > "$work/in"
runin "$work/in" set dev/APP_TOKEN
run materialise dev "$work/out2"
grep -qF "APP_TOKEN='p@ss word'" "$work/out2/.env" || fail "quoting: $(cat "$work/out2/.env")"
ok "a runtime value with a space is single-quoted in the .env file"

printf '{"APP_TOKEN":"a","DATABASE_URL":"b","SERVER_IP":"c","APP_DOMAIN":"d"}' > "$work/json-in"
runin "$work/json-in" materialise dev "$work/out3" --from-json
expect_ok "from-json"
grep -qF "DATABASE_URL=b" "$work/out3/.env" || fail "from-json .env: $(cat "$work/out3/.env")"
ok "materialise --from-json reads one JSON object of values on stdin"

printf '{"APP_TOKEN":"SECRET\\nVAL","DATABASE_URL":"b","SERVER_IP":"c","APP_DOMAIN":"d"}' > "$work/json-bad"
runin "$work/json-bad" materialise dev "$work/out4" --from-json
expect_fail "line break"
expect_text "line break" "APP_TOKEN holds a line break"
expect_absent "line break" "SECRET"
ok "a value with a line break is refused by name, never shown"

printf '{"APP_TOKEN":"a"}' > "$work/json-short"
runin "$work/json-short" materialise dev "$work/out5" --from-json
expect_fail "missing in json"
expect_text "missing in json" "missing for dev: DATABASE_URL"
ok "materialise --from-json names every missing key"

# --- drift with the local-file vault (no times, so no age check) ------------

reset_state
fill dev
fill prod
bash "$here/vault/local-file.sh" set demo/dev/OLD < /dev/null
run drift
expect_fail "drift extra in vault"
expect_text "drift extra in vault" "vault-extra: dev/OLD"
rm -f "$work/gh/dev__APP_TOKEN"
printf 'x' > "$work/gh/dev__GONE"
run drift
expect_fail "drift"
expect_text "drift" "store-missing: dev/APP_TOKEN"
expect_text "drift" "store-extra: dev/GONE"
ok "drift names a missing store copy, a vault extra and a store extra"

reset_state
fill dev
fill prod
run upload all
run drift
expect_ok "drift clean"
expect_text "drift clean" "no drift"
ok "drift reports no drift once the vault and the store agree"

# --- rm and dump ------------------------------------------------------------

reset_state
fill dev
run rm dev/APP_TOKEN
expect_ok "rm"
[ ! -e "$work/gh/dev__APP_TOKEN" ] || fail "rm left the store copy"
run get dev/APP_TOKEN
expect_fail "get after rm"
ok "rm removes the value from the vault and the store"

reset_state
run dump
expect_fail "dump"
expect_text "dump" "usage"
ok "there is no dump command"

# --- a bounded gh call ------------------------------------------------------

mkrepo
reset_state
fill dev
GH_STUB_SLEEP=5 CI_SECRETS_BOUND_SECONDS=1 run upload dev
expect_fail "bounded upload"
expect_text "bounded upload" "adapter failed on set"
ok "a gh call that runs past the bound is stopped and fails the command"

echo "secrets_commands_test: all cases pass"
