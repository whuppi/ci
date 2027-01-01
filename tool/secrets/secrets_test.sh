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

# --- ci and org declarations ------------------------------------------------

mkrepo
printf 'RELEASE_TOKEN=\n' > "$repo/ci.secrets"
printf 'CI_ACTIONS_TOKEN=\n' > "$repo/org.secrets"
cfg vault=local-file store=github ci=ci.secrets org=org.secrets environments=release
reset_state
run check
expect_fail "check ci and org empty"
expect_text "check ci and org empty" "missing: release/RELEASE_TOKEN"
expect_text "check ci and org empty" "missing: org/CI_ACTIONS_TOKEN"
ok "check names a ci name in its environment and an org name in the org scope"

printf 'ci-value' > "$work/in"
runin "$work/in" set release/RELEASE_TOKEN
expect_ok "set ci name"
[ "$(cat "$GH_STUB_DIR/release__RELEASE_TOKEN")" = "ci-value" ] || fail "ci name not in the environment store"
ok "a ci name is set in its environment"

printf 'org-value' > "$work/in"
runin "$work/in" set org/CI_ACTIONS_TOKEN
expect_ok "set org name"
[ "$(cat "$GH_STUB_DIR/org__CI_ACTIONS_TOKEN")" = "org-value" ] || fail "org name not in the org store"
grep -qF "secret set CI_ACTIONS_TOKEN --org whuppi --visibility all" "$work/gh.log" || fail "org set arguments: $(cat "$work/gh.log")"
ok "an org name is set in the organisation's store, visible to every repository"

git -C "$repo" remote set-url origin https://github.com/example/demo.git
reset_state
printf 'x' > "$work/in"
runin "$work/in" set org/CI_ACTIONS_TOKEN
expect_ok "org set with an https remote"
grep -qF "secret set CI_ACTIONS_TOKEN --org example " "$work/gh.log" || fail "owner of an https remote: $(cat "$work/gh.log")"
git -C "$repo" remote set-url origin git@github.com:whuppi/demo.git
ok "the organisation is the owner of the origin remote, in an https or an scp-style URL"

runin "$work/in" set CI_ACTIONS_TOKEN
expect_fail "org name without the org scope"
expect_text "org name without the org scope" "is an organisation secret: write it as org/CI_ACTIONS_TOKEN"
runin "$work/in" set org/RELEASE_TOKEN
expect_fail "ci name in the org scope"
expect_text "ci name in the org scope" "environment 'org' is not declared"
ok "an organisation name needs the org scope, and a ci name is refused in it"

put_mark='--method PUT repos/{owner}/{repo}/environments/release '
puts() { grep -cF -- "$put_mark" "$work/gh.log" || true; }
reset_state
rm -rf "$GH_STUB_ENVS"
printf 'v' > "$work/in"
runin "$work/in" set release/RELEASE_TOKEN
expect_ok "set into a missing environment"
[ "$(puts)" = 1 ] || fail "a missing environment did not get exactly one PUT: $(cat "$work/gh.log")"
jq -e '.protection_rules[0].reviewers | length == 1' "$GH_STUB_ENVS/release" > /dev/null || fail "the created environment is bare"
jq -e '.can_admins_bypass == false' "$GH_STUB_ENVS/release" > /dev/null || fail "the created environment lets an admin bypass it"
[ "$(cat "$GH_STUB_DIR/release__RELEASE_TOKEN")" = "v" ] || fail "the secret did not land"
ok "a missing environment is created with its stated reviewer and no bypass, then takes the secret"

runin "$work/in" set release/RELEASE_TOKEN
expect_ok "second set of an environment secret"
[ "$(puts)" = 1 ] || fail "a second set put the environment again: $(cat "$work/gh.log")"
ok "a second set finds the environment and does not PUT it again"

jq '.can_admins_bypass = true' "$GH_STUB_ENVS/release" > "$work/bypass"
cp "$work/bypass" "$GH_STUB_ENVS/release"
rm "$GH_STUB_DIR/release__RELEASE_TOKEN"
runin "$work/in" set release/RELEASE_TOKEN
expect_fail "an environment an admin may bypass"
expect_text "an environment an admin may bypass" "lets an administrator bypass"
[ ! -e "$GH_STUB_DIR/release__RELEASE_TOKEN" ] || fail "the secret was set while the bypass was on"
ok "an environment that an admin may bypass takes no secret"

reset_state
live_env release
printf 'v' > "$work/in"
runin "$work/in" set release/RELEASE_TOKEN
expect_ok "set into an existing environment"
[ "$(puts)" = 0 ] || fail "an existing environment was PUT: $(cat "$work/gh.log")"
[ "$(cat "$GH_STUB_DIR/release__RELEASE_TOKEN")" = "v" ] || fail "the secret did not land in the existing environment"
ok "an environment that holds its stated rules is never PUT"

reset_state
mkdir -p "$GH_STUB_ENVS"
printf '{"name":"release","protection_rules":[],"deployment_branch_policy":null}\n' > "$GH_STUB_ENVS/release"
printf 'v' > "$work/in"
runin "$work/in" set release/RELEASE_TOKEN
expect_fail "set into a bare environment"
expect_text "set into a bare environment" "differs in its reviewers"
[ ! -e "$GH_STUB_DIR/release__RELEASE_TOKEN" ] || fail "a secret landed in a bare environment"
[ "$(puts)" = 0 ] || fail "a bare environment was PUT: $(cat "$work/gh.log")"
ok "an environment that differs from the file takes no secret and is not rewritten"

reset_state
printf '%s\n' 'approvals: 0' 'code_owners: false' 'dismiss_stale: false' > "$repo/.github/reviews.yml"
rm -rf "$GH_STUB_ENVS"
printf 'v' > "$work/in"
runin "$work/in" set release/RELEASE_TOKEN
expect_fail "set into an unstated environment"
expect_text "set into an unstated environment" "states no environment"
[ ! -e "$GH_STUB_DIR/release__RELEASE_TOKEN" ] || fail "a secret landed in an unstated environment"
ok "an environment the file does not state is not created and takes no secret"
printf '%s\n' 'approvals: 0' 'code_owners: false' 'dismiss_stale: false' 'environments:' \
  '  release: { reviewers: [ann] }' > "$repo/.github/reviews.yml"

reset_state
printf 'v' > "$work/in"
export GH_STUB_GET_STATUS=500
runin "$work/in" set release/RELEASE_TOKEN
unset GH_STUB_GET_STATUS
expect_fail "environment read answers 500"
expect_text "environment read answers 500" "answered 500"
[ "$(puts)" = 0 ] || fail "a 500 led to a PUT: $(cat "$work/gh.log")"
[ ! -e "$GH_STUB_DIR/release__RELEASE_TOKEN" ] || fail "the secret was set after a 500"
ok "an environment read that answers 500 fails, with no PUT and no secret"

reset_state
rm -rf "$GH_STUB_ENVS"
printf 'v' > "$work/in"
export GH_STUB_API_FAIL=1
runin "$work/in" set release/RELEASE_TOKEN
unset GH_STUB_API_FAIL
expect_fail "environment PUT fails"
[ ! -e "$GH_STUB_DIR/release__RELEASE_TOKEN" ] || fail "the secret was set though its environment failed"
ok "a failed environment PUT stops the set: no secret lands in an environment that was not created"

reset_state
printf 'v' > "$work/in"
runin "$work/in" set release/RELEASE_TOKEN
printf 'o' > "$work/in"
runin "$work/in" set org/CI_ACTIONS_TOKEN
run check
expect_ok "check ci and org set"
expect_text "check ci and org set" "ok: 2 names in 2 scope(s)"
run upload all
expect_ok "upload ci and org"
run drift
expect_ok "drift ci and org"
expect_text "drift ci and org" "no drift"
run list org
expect_ok "list org"
expect_text "list org" "CI_ACTIONS_TOKEN"
ok "check, upload, list and drift cover the ci name in its environment and the org name in its scope"

reset_state
printf 'v' > "$work/in"
runin "$work/in" set release/RELEASE_TOKEN
run materialise release "$work/outci"
expect_ok "materialise with only ci and org names"
[ ! -e "$work/outci/.env" ] || fail "materialise wrote a .env for ci names"
ok "materialise writes nothing for ci and org names, which no file of the repository reads"

printf 'RELEASE_TOKEN=\n' > "$repo/ci.secrets"
printf 'RELEASE_TOKEN=\n' > "$repo/org.secrets"
cfg vault=local-file store=github ci=ci.secrets org=org.secrets environments=release
run check
expect_fail "name in ci and org"
expect_text "name in ci and org" "RELEASE_TOKEN is declared twice"
ok "a name declared in a ci file and an org file is refused"

cfg vault=local-file store=github ci=ci.secrets environments=org
run check
expect_fail "org as an environment"
expect_text "org as an environment" "org is the organisation's scope, not an environment"
ok "an environment named org is refused: that scope is the organisation's"

echo "secrets_test: all cases pass"
