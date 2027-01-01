#!/usr/bin/env bash
# Proves check_environments.sh, print_environments.sh and environments_lib.sh
# offline, on a stub gh: a missing environment, no reviewer, another reviewer,
# another branch list, a live one the file does not state, the administrators'
# bypass, the production environment, an answer that cannot be read, a private
# repository with and without reviewers that GitHub holds, and the printed calls
# run twice. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin" "$dir/repo/.github"
cat > "$dir/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB/calls"
for a in "$@"; do
  case "$a" in
    repos/*) path="$a" ;;
    users/*) echo 7; exit 0 ;;
    orgs/*) echo 9; exit 0 ;;
  esac
done
if [ -n "${FAIL_PATH:-}" ]; then
  case "$path" in *"$FAIL_PATH"*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;; esac
fi
case "$*" in
  *"--method PUT"*) cat > "$STUB/put"; exit 0 ;;
  *"--method POST"*)
    for a in "$@"; do case "$a" in name=*) name="${a#name=}" ;; esac; done
    env="${path%/deployment-branch-policies}"; env="${env##*/}"
    # GitHub refuses a pattern that is there.
    if grep -qxF "$name" "$STUB/names-$env" 2>/dev/null; then echo "gh: already exists (HTTP 303)" >&2; exit 1; fi
    echo "$name" >> "$STUB/names-$env"
    exit 0
    ;;
esac
case "$path" in
  */deployment-branch-policies*)
    env="${path%/deployment-branch-policies*}"; env="${env##*/}"
    case "$*" in
      *"--jq .branch_policies[].name"*) cat "$STUB/names-$env" 2>/dev/null || true ;;
      *) cat "$STUB/policies-$env.json" ;;
    esac
    ;;
  */environments\?*) cat "$STUB/envs.json" ;;
  *) cat "$STUB/repo.json" ;;
esac
EOF
chmod +x "$dir/bin/gh"

reviews() { printf 'approvals: 1\ncode_owners: false\ndismiss_stale: true\nenvironments:\n%s\n' "$1" > "$dir/repo/.github/reviews.yml"; }
visibility() { printf '{"private": %s}\n' "$1" > "$dir/repo.json"; }
# env_json <name> <reviewers json or none> <policy json> [prevent_self_review] [bypass]
env_json() {
  local rules='[]'
  if [ "$2" != none ]; then
    rules="$(jq -cn --argjson r "$2" --argjson p "${4:-false}" '[{type: "required_reviewers", prevent_self_review: $p, reviewers: $r}]')"
  fi
  jq -cn --arg n "$1" --argjson rules "$rules" --argjson policy "$3" --argjson bypass "${5:-false}" \
    '{name: $n, protection_rules: $rules, deployment_branch_policy: $policy, can_admins_bypass: $bypass}'
}
live() {
  printf '%s\n' "$@" | jq -s '[{total_count: length, environments: .}]' > "$dir/envs.json"
}
user() { printf '{"type": "User", "reviewer": {"login": "%s"}}' "$1"; }
team='{"type": "Team", "reviewer": {"slug": "maint", "html_url": "https://github.com/orgs/acme/teams/maint"}}'
custom='{"protected_branches": false, "custom_branch_policies": true}'

# run <expected exit> [VAR=value...] -- [check arguments...]
run() {
  local want="$1" got=0
  shift
  local -a vars=()
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do vars+=("$1"); shift; done
  [ "$#" -gt 0 ] && shift
  : > "$dir/calls"
  env -u PROD_BRANCH PATH="$dir/bin:$PATH" STUB="$dir" REPOSITORY=acme/pkg ${vars[@]+"${vars[@]}"} \
    bash "$here/check_environments.sh" "$@" "$dir/repo" > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "exit $got, expected $want"; fi
}
has() { grep -F -- "$1" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "output lacks: $1"; }; }
hasnt() { if grep -F -- "$1" "$dir/out" > /dev/null; then cat "$dir/out" >&2; fail "output has: $1"; fi; }

visibility false
reviews '  prod: { reviewers: [ann] }'
live "$(env_json prod "[$(user ann)]" null)"
run 0
has "environments of acme/pkg match the file: 1 stated"
ok "the live environment that matches the file passes"

live "$(env_json prod "[$(user ANN)]" null)"
run 0
ok "a reviewer's login is compared without its case"

live
run 1
has 'environment "prod" is stated in .github/reviews.yml and does not exist on GitHub'
ok "a missing environment is red"

live "$(env_json prod none null)"
run 1
has 'differs in its reviewers: live "none", file ["ann"]'
ok "a live environment with no reviewer is red"

live "$(env_json prod "[$(user bob)]" null)"
run 1
has 'differs in its reviewers: live ["bob"], file ["ann"]'
live "$(env_json prod "[$(user ann), $(user bob)]" null)"
run 1
ok "another reviewer, or one too many, is red"

live "$(env_json prod "[$(user ann)]" null true)"
run 1
has "differs in self_review: live false, file true"
ok "a self review setting that differs is red"

live "$(env_json prod "[$(user ann)]" null false true)"
run 1
has "lets an administrator bypass its rules: an admin applies"
live "$(env_json prod "[$(user ann)]" null | jq -c 'del(.can_admins_bypass)')"
run 1
has "cannot read whether an administrator may bypass"
ok "a bypass that is on, or that the answer does not say, is red"

reviews '  prod: { reviewers: [acme/maint], self_review: false }'
live "$(env_json prod "[$team]" null true)"
run 0
ok "a team reviewer is compared as org/slug"

reviews '  prod: { reviewers: [ann], branches: [prod] }'
live "$(env_json prod "[$(user ann)]" "$custom")"
printf '[{"total_count": 1, "branch_policies": [{"name": "prod", "type": "branch"}]}]\n' > "$dir/policies-prod.json"
run 0
printf '[{"total_count": 1, "branch_policies": [{"name": "main", "type": "branch"}]}]\n' > "$dir/policies-prod.json"
run 1
has 'differs in its branches: live ["main"], file ["prod"]'
live "$(env_json prod "[$(user ann)]" null)"
run 1
has "differs in its branches: live null"
ok "a branch limit is compared, and a missing one is red"

reviews '  prod: { reviewers: [ann] }'
live "$(env_json prod "[$(user ann)]" "$custom")"
printf '[{"total_count": 1, "branch_policies": [{"name": "prod", "type": "branch"}]}]\n' > "$dir/policies-prod.json"
run 1
ok "a live branch limit the file does not state is red"

live "$(env_json prod "[$(user ann)]" null)" "$(env_json github-pages none null)"
run 1
has 'environment "github-pages" exists on GitHub and .github/reviews.yml does not state it'
ok "a live environment the file does not state is red"

run 0 -- --only prod
ok "--only compares one environment alone"
run 1 -- --only dev
has 'states no environment "dev"'
ok "--only refuses an environment the file does not state"

# --- the production environment, in a public repository -----------------------
reviews '  prod: { reviewers: none, why: x }'
live "$(env_json prod none null)"
run 1
has 'environment "prod" is the production environment and .github/reviews.yml states no reviewer'
reviews '  stable: { reviewers: none, why: x }'
live "$(env_json stable none null)"
run 0
run 1 PROD_BRANCH=stable
has 'environment "stable" is the production environment'
reviews '  dev: { reviewers: none, why: x }
  prod: { reviewers: [ann] }'
live "$(env_json dev none null)" "$(env_json prod "[$(user ann)]" null)"
run 0
ok "the production environment, named by the production branch, may not say none on a public repository"

# --- unreadable answers -------------------------------------------------------
reviews '  prod: { reviewers: [ann] }'
live "$(env_json prod "[$(user ann)]" null)"
run 1 FAIL_PATH=environments
has "cannot read the environments of acme/pkg"
has "HTTP 404"
run 1 FAIL_PATH=repos/acme/pkg
has "cannot read the visibility of acme/pkg"
printf '{}\n' > "$dir/repo.json"
run 1
has "cannot read the visibility"
visibility false
reviews '  prod: { reviewers: [ann], branches: [prod] }'
live "$(env_json prod "[$(user ann)]" "$custom")"
run 1 FAIL_PATH=deployment-branch-policies
has "cannot read the branch policies of environment prod"
ok "an answer that cannot be read is red by name"

# --- a private repository -----------------------------------------------------
visibility true
reviews '  prod: { reviewers: none, why: "the free plan holds no approval" }'
live "$(env_json prod none null false true)"
run 0
has 'no person approves environment "prod" of this private repository: the free plan holds no approval'
run 0 -- --only prod
live
run 0 -- --only prod
has "no person approves"
run 1 -- --only prod --exists
has "does not exist on GitHub"
ok "a private repository that states none passes, prod too, and prints the why; only the store asks for the environment"

reviews '  prod: { reviewers: [ann] }'
live "$(env_json prod none null)"
run 1 -- --only prod
has "GitHub does not hold them in this private repository"
has "make the repository public, or state reviewers: none with a why"
has "a GitHub plan that holds reviewers"
live
run 1 -- --only prod
has "GitHub does not hold it in this private repository"
ok "a private repository whose file names reviewers that GitHub does not hold is refused, with the ways out"

live "$(env_json prod "[$(user ann)]" null)"
run 0 -- --only prod
hasnt "no person approves"
live "$(env_json prod "[$(user bob)]" null)"
run 1
has "differs in its reviewers"
live "$(env_json prod "[$(user ann)]" null false true)"
run 1
has "lets an administrator bypass"
reviews '  prod: { reviewers: none, why: x }'
live "$(env_json prod "[$(user ann)]" null)"
run 1
has "differs in its reviewers"
ok "where a private repository does hold reviewers, it is compared like a public one"
visibility false

rm "$dir/repo/.github/reviews.yml"
live
run 0
live "$(env_json prod "[$(user ann)]" null)"
run 1
ok "no reviews.yml states nothing, so a live environment is red"

# --- what the file may hold ---------------------------------------------------
refused() {
  reviews "$1"
  live
  run 1
  has "$2"
}
refused '  dev: { reviewers: none }' "needs a one-line why"
refused '  dev: { why: x }' "reviewers is required"
refused '  dev: { reviewers: [] }' "one to six"
refused '  dev: { reviewers: [a, b, c, d, e, f, g] }' "one to six"
refused '  dev: { reviewers: [ann, ANN] }' "one to six different"
refused '  dev: { reviewers: [ann], why: x }' "why belongs to reviewers: none alone"
refused '  dev: { reviewers: [ann], nope: 1 }' 'unknown key "nope"'
refused '  dev: { reviewers: [ann], branches: [] }' "branches must be a list"
refused '  dev: { reviewers: [ann], self_review: yes-please }' "self_review must be true or false"
refused '  dev: { reviewers: none, why: x, self_review: false }' "self_review has no meaning"
ok "every fault of the file is refused and named"

# --- the printed calls ---------------------------------------------------------
reviews '  dev: { reviewers: none, why: x }
  prod: { reviewers: [ann, acme/maint], branches: [prod], self_review: false }'
bash "$here/print_environments.sh" "$dir/repo" > "$dir/printed"
[ "$(wc -l < "$dir/printed" | tr -d ' ')" = 3 ] || { cat "$dir/printed"; fail "three lines expected"; }
apply() { PATH="$dir/bin:$PATH" STUB="$dir" bash -euo pipefail "$dir/printed" > "$dir/applied" 2> "$dir/err" || { cat "$dir/err" >&2; fail "$1"; }; }
: > "$dir/calls"
apply "the first application"
jq -e '. == {prevent_self_review: true, can_admins_bypass: false, reviewers: [{type: "User", id: 7}, {type: "Team", id: 9}], deployment_branch_policy: {protected_branches: false, custom_branch_policies: true}}' \
  "$dir/put" > /dev/null || { cat "$dir/put"; fail "the PUT body of prod"; }
[ "$(cat "$dir/names-prod")" = prod ] || fail "no branch pattern was added"
if grep -qi untick "$dir/printed"; then fail "a line still asks an admin to untick"; fi
ok "the printed calls set the reviewers, ids looked up, the branch patterns, and the bypass off"
apply "a second application of an unchanged file"
[ "$(cat "$dir/names-prod")" = prod ] || fail "the pattern was added twice"
ok "a second application of an unchanged file is clean"
reviews '  dev: { reviewers: none, why: x }'
bash "$here/print_environments.sh" --only dev "$dir/repo" > "$dir/printed"
apply "dev"
jq -e '.reviewers == null and .deployment_branch_policy == null and .can_admins_bypass == false' "$dir/put" > /dev/null || fail "the PUT body of dev"
ok "reviewers: none sets none"
echo "check_environments_test: all cases pass"
