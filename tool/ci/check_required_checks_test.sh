#!/usr/bin/env bash
# Tests of check_required_checks.sh offline: a fixture repository, and a stub
# gh on PATH that prints the pages a case names (as --paginate --slurp prints
# them: one array of the pages' arrays) and records its arguments, so no
# request leaves the machine. Needs yq and jq. Run by `make test-tools`.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
cat > "$dir/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_ARGS"
if [ -n "${FAKE_FAIL:-}" ]; then echo "HTTP 500" >&2; exit 1; fi
cat "$FAKE_RULES"
EOF
chmod +x "$dir/bin/gh"

# The repository: one pull request workflow with a gate, and a caller of the
# reusable pr-checks, so the one required name is "gate: Checks".
repo="$dir/repo"
mkdir -p "$repo/.github/workflows" "$repo/.ci-tool/.github/workflows"
cat > "$repo/.ci-tool/.github/workflows/pr-checks.yml" <<'EOF'
name: PR Checks
on:
  workflow_call:
jobs:
  conventional-commit:
    name: Conventional Commit
    steps:
      - run: echo one
  workflow-lint:
    name: Workflow lint
    steps:
      - run: echo two
EOF
cat > "$repo/.github/workflows/ci.yml" <<'EOF'
name: Checks
on:
  pull_request:
jobs:
  gate-ci:
    name: "gate: Checks"
    steps:
      - run: echo gate
EOF
cat > "$repo/.github/workflows/pr.yml" <<'EOF'
name: PR
on:
  pull_request:
jobs:
  checks:
    name: Pull request checks
    uses: whuppi/ci/.github/workflows/pr-checks.yml@v9.0.3
EOF

# rule <name...>: one required_status_checks rule over the given contexts.
rule() {
  local list="" name
  for name in "$@"; do
    list="$list{\"context\":\"$name\"},"
  done
  printf '{"type":"required_status_checks","ruleset_id":1,"parameters":{"required_status_checks":[%s]}}' "${list%,}"
}

# page <rule...>: one page of the rules response, a JSON array of its rules.
page() {
  local out="" r
  for r in "$@"; do out="$out$r,"; done
  printf '[%s]' "${out%,}"
}

# pages <page...>: the --slurp response, one array of the pages.
pages() {
  local out="" p
  for p in "$@"; do out="$out$p,"; done
  printf '[%s]\n' "${out%,}"
}

all="$(rule "gate: Checks")"
nff='{"type":"non_fast_forward","ruleset_id":1}'
del='{"type":"deletion","ruleset_id":1}'

# check <name> <status wanted> <rules json> [text the output must hold]
check() {
  local name="$1" want="$2" rules="$3" text="${4:-}" status=0 out
  printf '%s\n' "$rules" > "$dir/rules.json"
  : > "$dir/args"
  out="$(cd "$repo" && PATH="$dir/bin:$PATH" FAKE_RULES="$dir/rules.json" FAKE_ARGS="$dir/args" \
    REPOSITORY=whuppi/demo BASE=dev PR_CHECKS="$repo/.ci-tool/.github/workflows/pr-checks.yml" \
    bash "$here/check_required_checks.sh" . 2>&1)" || status=$?
  if [ "$status" != "$want" ]; then fail "$name: exit $status, expected $want: $out"; fi
  if [ -n "$text" ] && ! grep -F -- "$text" <<< "$out" > /dev/null; then
    fail "$name: no \"$text\" in: $out"
  fi
  grep -F -- "--paginate --slurp" "$dir/args" > /dev/null || fail "$name: gh was not asked for every page: $(cat "$dir/args")"
  ok "$name"
}

check "rules that name exactly the tree's checks, and refuse a force push and a delete, pass" 0 \
  "$(pages "$(page "$all" "$nff" "$del")")" \
  "required checks of dev match the tree: 1 names"

check "a required name with no job fails: it would wait forever" 1 \
  "$(pages "$(page "$(rule "gate: Checks" "gate: Platforms")")")" \
  "required check \"gate: Platforms\" has no job in this repository: pull requests to dev would wait forever"

check "a computed name with no rule fails: nobody must pass it" 1 \
  "$(pages "$(page "$(rule "gate: Other")")")" \
  "check \"gate: Checks\" has no rule on dev: nobody must pass it"

check "a branch with no rules fails and names the ruleset" 1 "$(pages "[]")" \
  "no active rules reach dev: apply the ruleset that tool/ci/print_ruleset.sh prints"

check "a branch with rules but no required status check fails and names the ruleset" 1 \
  "$(pages '[{"type":"non_fast_forward","ruleset_id":1}]')" \
  "the rules of dev require no status check: apply the ruleset that tool/ci/print_ruleset.sh prints"

check "a branch whose rules lack deletion fails: a branch must refuse a delete" 1 \
  "$(pages "$(page "$all" "$nff")")" \
  "the rules of dev lack deletion: a branch must refuse it"

check "a branch whose rules lack non_fast_forward fails: a branch must refuse a force push" 1 \
  "$(pages "$(page "$all" "$del")")" \
  "the rules of dev lack non_fast_forward: a branch must refuse it"

# Two pages: the names on the second page count, and a name on it that no job
# holds is found, so the second page is read and judged.
check "a rule on the second page counts" 0 \
  "$(pages "$(page "$(rule "gate: Checks")" "$nff" "$del")" "$(page "$(rule "gate: Checks")")")" \
  "required checks of dev match the tree: 1 names"

check "a name on the second page with no job is found" 1 \
  "$(pages "$(page "$(rule "gate: Checks")")" "$(page "$(rule "gate: Ghost")")")" \
  "required check \"gate: Ghost\" has no job in this repository"

# A page that fails is a failed run, never a shorter list.
status=0
: > "$dir/args"
(cd "$repo" && PATH="$dir/bin:$PATH" FAKE_FAIL=1 FAKE_RULES="$dir/rules.json" FAKE_ARGS="$dir/args" \
  REPOSITORY=whuppi/demo BASE=dev PR_CHECKS="$repo/.ci-tool/.github/workflows/pr-checks.yml" \
  bash "$here/check_required_checks.sh" . > "$dir/out" 2>&1) || status=$?
[ "$status" != 0 ] || fail "a failed page passed: $(cat "$dir/out")"
ok "a failed page request fails the run"

# The pull_request rule: the tree prints one from .github/reviews.yml, and the
# live rule must hold each of its parameters.
prule() { # prule <approval count>: a live pull_request rule with that count
  printf '{"type":"pull_request","ruleset_id":1,"parameters":{"required_approving_review_count":%s,"require_code_owner_review":true,"dismiss_stale_reviews_on_push":true,"require_last_push_approval":false,"required_review_thread_resolution":false,"allowed_merge_methods":["merge","squash","rebase"]}}' "$1"
}
owned="$dir/owned"
cp -R "$repo" "$owned"
mkdir -p "$owned/.github"
printf '* @whuppi/ci-maintainers\n' > "$owned/.github/CODEOWNERS"
printf 'approvals: 2\ncode_owners: true\ndismiss_stale: true\n' > "$owned/.github/reviews.yml"

# owned_check <name> <status wanted> <rules json> <text the output must hold>
owned_check() {
  local name="$1" want="$2" rules="$3" text="$4" status=0 out
  printf '%s\n' "$rules" > "$dir/rules.json"
  : > "$dir/args"
  out="$(cd "$owned" && PATH="$dir/bin:$PATH" FAKE_RULES="$dir/rules.json" FAKE_ARGS="$dir/args" \
    REPOSITORY=whuppi/demo BASE=dev PR_CHECKS="$owned/.ci-tool/.github/workflows/pr-checks.yml" \
    bash "$here/check_required_checks.sh" . 2>&1)" || status=$?
  if [ "$status" != "$want" ]; then fail "$name: exit $status, expected $want: $out"; fi
  grep -F -- "$text" <<< "$out" > /dev/null || fail "$name: no \"$text\" in: $out"
  ok "$name"
}

owned_check "a live pull_request rule that reviews.yml states passes" 0 \
  "$(pages "$(page "$all" "$nff" "$del" "$(prule 2)")")" \
  "required checks of dev match the tree: 1 names"

owned_check "a live approval count that reviews.yml does not state fails, naming the parameter" 1 \
  "$(pages "$(page "$all" "$nff" "$del" "$(prule 1)")")" \
  "the pull_request rule on dev differs from the tree in required_approving_review_count: live 1, tree 2"

owned_check "a branch with no pull_request rule fails when the tree prints one" 1 \
  "$(pages "$(page "$all" "$nff" "$del")")" \
  "the rules of dev carry 0 pull_request rules; the tree prints exactly one"

check "a live pull_request rule fails when the tree states no review rule" 1 \
  "$(pages "$(page "$all" "$nff" "$del" "$(prule 2)")")" \
  "the rules of dev carry a pull_request rule that the tree prints none for"

echo "check_required_checks_test: all cases pass"
