#!/usr/bin/env bash
# Tests: tool/secrets/vault/bitwarden.sh
# Proves the Bitwarden vault adapter and the drift age check, against the stub bws
# (it records its arguments, prints the projects and the secrets it is given) and
# the stub gh. The harness is secrets_harness.sh. Run by `make test-tools`.
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=secrets_harness.sh
. "$here/secrets_harness.sh"

# bw_settings <project>: writes the developer's settings file for the stub bws.
bw_settings() {
  mkdir -p "$work/config/ci-secrets"
  printf 'bitwarden_server=https://vault.example\nbitwarden_project=%s\ntoken_command=echo tok-123\n' "$1" > "$work/config/ci-secrets/settings"
}

mkrepo
cfg vault=bitwarden store=github deploy=.deploy/secrets.json.example runtime=.env.example environments=dev
reset_state
run list
expect_fail "bitwarden no settings"
expect_text "bitwarden no settings" "$work/config/ci-secrets/settings"
mkdir -p "$work/config/ci-secrets"
printf 'bitwarden_server=https://vault.example\nbitwarden_project=%s\n' "$BW_PROJECT" > "$work/config/ci-secrets/settings"
run list
expect_fail "bitwarden no token line"
expect_text "bitwarden no token line" "has no token_command= line"
ok "a missing settings file or line is named by its path and line"

# --- reads ------------------------------------------------------------------

reset_state
bw_settings "$BW_PROJECT"
printf '[{"id":"i1","key":"demo/dev/APP_TOKEN","value":"bw-val","revisionDate":"2026-01-01T00:00:00Z"},{"id":"i2","key":"other/x","value":"y"}]\n' > "$BWS_STUB_JSON"
run get dev/APP_TOKEN
expect_ok "bitwarden get"
[ "$out" = "bw-val" ] || fail "bitwarden get: '$out'"
grep -qx "tok-123" "$work/bws-env.log" || fail "token not given to bws in its environment"
if grep -qF "tok-123" "$work/bws.log"; then fail "the token reached bws's argument list"; fi
grep -qF -- "--server-url https://vault.example secret list $BW_PROJECT" "$work/bws.log" || fail "bws was not called with the server and the project ID: $(cat "$work/bws.log")"
ok "bitwarden reads the value through bws, the token in its environment and never in an argument"

run list dev
expect_ok "bitwarden list"
expect_text "bitwarden list" "demo/dev/APP_TOKEN"
run rm dev/APP_TOKEN
expect_ok "bitwarden rm"
grep -qF "secret delete i1" "$work/bws.log" || fail "bitwarden rm did not delete the secret's id"
ok "bitwarden rm deletes by the secret's id"

# --- the project: an ID, or a name that resolves to exactly one project -----

reset_state
bw_settings "$BW_PROJECT"
printf '[]\n' > "$BWS_STUB_JSON"
run list dev
expect_ok "project given as an ID"
if grep -qF "project list" "$work/bws.log"; then fail "an ID was resolved by name"; fi
ok "a project setting that is an ID is used as it is"

reset_state
bw_settings "Demo"
printf '[{"id":"%s","name":"Demo"},{"id":"other","name":"Other"}]\n' "$BW_PROJECT" > "$BWS_STUB_PROJECTS"
run list dev
expect_ok "project named"
grep -qF "secret list $BW_PROJECT" "$work/bws.log" || fail "the name did not resolve to its ID: $(cat "$work/bws.log")"
grep -qF "project list" "$work/bws.log" || fail "no project list call for a name"
ok "a project named in the settings resolves to its ID through project list"

reset_state
bw_settings "Demo"
printf '[{"id":"other","name":"Other"}]\n' > "$BWS_STUB_PROJECTS"
run list dev
expect_fail "no project named"
expect_text "no project named" "0 projects are named Demo"
ok "a project name that matches no project is refused"

reset_state
bw_settings "Demo"
printf '[{"id":"a","name":"Demo"},{"id":"b","name":"Demo"}]\n' > "$BWS_STUB_PROJECTS"
run list dev
expect_fail "two projects named"
expect_text "two projects named" "2 projects are named Demo"
ok "a project name that matches two projects is refused"
printf '[{"id":"%s","name":"Demo"}]\n' "$BW_PROJECT" > "$BWS_STUB_PROJECTS"

# --- set: the value goes to bws as an argument, the store gets it on stdin ---

reset_state
bw_settings "$BW_PROJECT"
printf '[{"id":"i1","key":"demo/dev/APP_TOKEN","value":"old","revisionDate":"2026-11-01T00:00:00Z"}]\n' > "$BWS_STUB_JSON"
setv dev/APP_TOKEN pw-two
expect_ok "bitwarden set edits"
grep -qF "secret edit --value pw-two i1" "$work/bws.log" || fail "bitwarden set did not edit the secret by id: $(cat "$work/bws.log")"
ok "bitwarden set edits an existing secret by its id, the value as the argument"

setv dev/DATABASE_URL pw-three
expect_ok "bitwarden set creates"
grep -qF "secret create demo/dev/DATABASE_URL pw-three $BW_PROJECT" "$work/bws.log" || fail "bitwarden set did not create the secret: $(cat "$work/bws.log")"
[ "$(cat "$GH_STUB_DIR/dev__DATABASE_URL")" = "pw-three" ] || fail "store did not receive the value through its stdin"
ok "bitwarden set creates a missing secret, and the store gets the value on stdin"

# --- drift age check: a store copy older than its vault entry ---------------

reset_state
bw_settings "$BW_PROJECT"
for n in APP_TOKEN DATABASE_URL SERVER_IP APP_DOMAIN; do : > "$GH_STUB_DIR/dev__$n"; done
printf '[{"id":"i1","key":"demo/dev/APP_TOKEN","value":"v","revisionDate":"2026-12-10T00:00:00Z"},{"id":"i2","key":"demo/dev/DATABASE_URL","value":"v","revisionDate":"2026-11-01T00:00:00Z"},{"id":"i3","key":"demo/dev/SERVER_IP","value":"v","revisionDate":"2026-11-01T00:00:00.123456Z"},{"id":"i4","key":"demo/dev/APP_DOMAIN","value":"v","revisionDate":"2026-11-01T00:00:00Z"}]\n' > "$BWS_STUB_JSON"
run drift
expect_fail "age: vault newer than store"
expect_text "age: vault newer than store" "store-older: dev/APP_TOKEN (store 2026-12-01T00:00:00Z, vault 2026-12-10T00:00:00Z)"
expect_absent "age: older vault is not a finding" "store-older: dev/DATABASE_URL"
expect_absent "age: a fractional vault time is read" "store-older: dev/SERVER_IP"
ok "drift names a store copy older than its vault entry, and no other"

printf '[{"id":"i1","key":"demo/dev/APP_TOKEN","value":"v","revisionDate":"2026-11-01T00:00:00Z"},{"id":"i2","key":"demo/dev/DATABASE_URL","value":"v","revisionDate":"2026-11-01T00:00:00Z"},{"id":"i3","key":"demo/dev/SERVER_IP","value":"v","revisionDate":"2026-11-01T00:00:00Z"},{"id":"i4","key":"demo/dev/APP_DOMAIN","value":"v","revisionDate":"2026-11-01T00:00:00Z"}]\n' > "$BWS_STUB_JSON"
run drift
expect_ok "age: store newer"
expect_text "age: store newer" "no drift"
ok "drift is clean when every store copy is as new as its vault entry"

echo "bitwarden_test: all cases pass"
