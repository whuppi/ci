#!/usr/bin/env bash
# Proves tool/secrets: the configuration, the declarations, the values and the
# repository without environments, against the local-file vault and the stub gh.
# The harness is secrets_harness.sh; the other tests are secrets_commands_test.sh
# and bitwarden_test.sh. Run by `make test-tools`.
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=secrets_harness.sh
. "$here/secrets_harness.sh"

# --- configuration ----------------------------------------------------------

mkrepo
rm "$repo/secrets.config"
run check
expect_fail "missing config"
expect_text "missing config" "secrets.config"
expect_text "missing config" "vault="
expect_text "missing config" "store="
ok "a missing secrets.config names the file and the lines it needs"

cfg vault=local-file store=github environments=dev bogus=1
run check
expect_fail "unknown key"
expect_text "unknown key" "secrets.config:4"
ok "an unknown key in secrets.config is refused at its line"

cfg vault=local-file store=github deploy=.deploy/secrets.json.example runtime=.env.example
run check
expect_fail "no environments line"
expect_text "no environments line" "environments= line"
ok "secrets.config must say its environments, even as an empty list"

cfg vault=local-file store=github environments=dev
run check
expect_fail "no declaration"
expect_text "no declaration" "nothing to declare"
ok "a config naming neither declaration file is refused"

mkrepo
cfg vault=nope store=github deploy=.deploy/secrets.json.example runtime=.env.example environments=dev
run check
expect_fail "unknown adapter"
expect_text "unknown adapter" "no vault adapter 'nope'"
ok "an unknown adapter name lists the shipped ones"

mkrepo
mkdir -p "$repo/adapters"
cat > "$repo/adapters/mine.sh" <<EOF
#!/usr/bin/env bash
echo "mine adapter" >&2
exec bash "$here/vault/local-file.sh" "\$@"
EOF
cfg vault=adapters/mine.sh store=github deploy=.deploy/secrets.json.example runtime=.env.example environments=dev
reset_state
setv dev/APP_TOKEN secret-one
run get dev/APP_TOKEN
expect_ok "repository's own adapter"
[ "$out" = "secret-one" ] || fail "own adapter get: '$out'"
case "$err" in *"mine adapter"*) ;; *) fail "own adapter not used: $err" ;; esac
ok "a path with a slash runs the repository's own adapter file"

# --- declarations -----------------------------------------------------------

mkrepo
reset_state
run check
expect_fail "check empty vault"
expect_text "check empty vault" "missing: dev/SERVER_IP"
expect_text "check empty vault" "missing: dev/APP_DOMAIN"
expect_text "check empty vault" "missing: prod/APP_TOKEN"
ok "check names every declared key, nested JSON keys joined by underscores and upper-cased"

printf '{"server":{"ip":""},"app":{"my-domain":""}}\n' > "$repo/.deploy/secrets.json.example"
run check
expect_fail "bad deploy key"
expect_text "bad deploy key" "the key app_my-domain does not make a name"
ok "a deploy key that does not make a name is refused"

printf '{"server":{"ip":""},"app":{"token":""}}\n' > "$repo/.deploy/secrets.json.example"
printf 'APP_TOKEN=\nDATABASE_URL=\n' > "$repo/.env.example"
printf 'APP_TOKEN=\n' >> "$repo/.env.example"
run check
expect_fail "duplicate name"
expect_text "duplicate name" "APP_TOKEN is declared twice"
ok "a name declared in both files is refused"

# --- values -----------------------------------------------------------------

mkrepo
reset_state
setv dev/APP_TOKEN "s3cret"
expect_ok "set"
run get dev/APP_TOKEN
expect_ok "get"
[ "$out" = "s3cret" ] || fail "get returned '$out'"
ok "set then get round-trips a value through the local-file vault"

case "$err" in *"plain text"*) ;; *) fail "local-file warning not printed: $err" ;; esac
ok "the local-file vault says on each use that its values are plain text"

rm -rf "$work/data"
run list dev
expect_ok "list on a fresh vault"
vault_file="$work/data/ci-secrets/demo.env"
mode=$(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$vault_file")
[ "$mode" = "0o600" ] || fail "vault file mode $mode, want 0o600"
ok "the local-file vault is created mode 600"

reset_state
printf 'TOP-SECRET-XYZ' > "$work/in"
runin "$work/in" set dev/APP_TOKEN
expect_ok "set for argv check"
if grep -qF "TOP-SECRET-XYZ" "$work/gh.log"; then fail "the value reached gh's argument list"; fi
[ "$(cat "$GH_STUB_DIR/dev__APP_TOKEN")" = "TOP-SECRET-XYZ" ] || fail "store did not receive the value on stdin"
ok "a value reaches the store on stdin and never in an argument list"

reset_state
printf 'trailing\n' > "$work/in"
runin "$work/in" set dev/APP_TOKEN
run get dev/APP_TOKEN
[ "$out" = "trailing" ] || fail "trailing newline kept: '$out'"
ok "one trailing newline of a value is not part of it"

runin "$work/in" set dev/NOT_DECLARED
expect_fail "undeclared name"
expect_text "undeclared name" "NOT_DECLARED is not a declared name"
ok "a name no declaration file declares is refused"

runin "$work/in" set staging/APP_TOKEN
expect_fail "undeclared environment"
expect_text "undeclared environment" "environment 'staging' is not declared"
ok "an environment secrets.config does not list is refused"

runin "$work/in" set APP_TOKEN
expect_fail "environment left out"
expect_text "environment left out" "needs an environment"
ok "a repository with environments refuses a name without one"

# --- without environments ---------------------------------------------------

mkrepo
cfg vault=local-file store=github deploy=.deploy/secrets.json.example runtime=.env.example environments=
reset_state
printf 'flat' > "$work/in"
runin "$work/in" set APP_TOKEN
expect_ok "set without environments"
case "$(cat "$GH_STUB_LOG")" in *"--env"*) fail "store got an environment flag with none declared" ;; esac
ok "with no environments the store gets repository secrets, with no environment flag"

runin "$work/in" set dev/APP_TOKEN
expect_fail "environment with none declared"
expect_text "environment with none declared" "no environments"
ok "a repository with no environments refuses an environment prefix"

echo "secrets_test: all cases pass"
