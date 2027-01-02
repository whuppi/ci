#!/usr/bin/env bash
# Tests of required_checks.sh: fixture repositories in a temp folder, each
# with a fixed tree, and the names it prints compared line for line: the gates
# of the pull request workflows, each under the name it carries on a pull
# request into the base branch, and no name of a reusable workflow's job.
# Offline; needs yq and jq. Run by `make test-tools`.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The reusable workflow as the pinned whuppi/ci holds it.
cat > "$dir/pr-checks.yml" <<'EOF'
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
  required-checks:
    name: Required checks
    steps:
      - run: echo three
EOF

# names <root>: the names the script prints for a root.
names() {
  PR_CHECKS="$dir/pr-checks.yml" bash "$here/required_checks.sh" "$1" "${2:-dev}"
}

# expect <name> <file of the wanted names> <file of the names printed>
expect() {
  if diff -u "$2" "$3" > "$3.diff"; then ok "$1"; else cat "$3.diff" >&2; fail "$1"; fi
}

# A repository: a pull request workflow with two gates and a plain job, a push
# workflow whose gate must not count, and a pull request workflow that calls the
# reusable pr-checks under a caller name.
repo="$dir/repo"
mkdir -p "$repo/.github/workflows"
cat > "$repo/.github/workflows/ci.yml" <<'EOF'
name: Checks
on:
  pull_request:
jobs:
  build:
    steps:
      - run: echo build
  gate-ci:
    name: "gate: Checks"
    if: always()
    needs: [build]
    steps:
      - run: echo gate
  full:
    name: "gate: Platforms"
    steps:
      - run: echo full
EOF
cat > "$repo/.github/workflows/nightly.yml" <<'EOF'
name: Nightly
on:
  schedule:
    - cron: "0 3 * * 1"
jobs:
  nightly:
    name: "gate: Nightly"
    steps:
      - run: echo nightly
EOF
cat > "$repo/.github/workflows/pr.yml" <<'EOF'
name: PR
on:
  pull_request:
    branches: [dev, prod]
jobs:
  checks:
    name: Pull request checks
    uses: whuppi/ci/.github/workflows/pr-checks.yml@v9.0.3
EOF

cat > "$dir/want-all" <<'EOF'
gate: Checks
gate: Platforms
EOF
names "$repo" > "$dir/got-all"
expect "every gate of a pull request workflow, sorted, and no job of a called reusable workflow" "$dir/want-all" "$dir/got-all"

# A workflow that calls pr-checks without a pull_request trigger adds nothing.
mkdir -p "$dir/push-repo/.github/workflows"
cp "$repo/.github/workflows/ci.yml" "$repo/.github/workflows/pr.yml" "$dir/push-repo/.github/workflows/"
cat > "$dir/push-repo/.github/workflows/push.yml" <<'EOF'
name: Push
on:
  push:
jobs:
  checks:
    uses: whuppi/ci/.github/workflows/pr-checks.yml@v9.0.3
EOF
names "$dir/push-repo" > "$dir/got-push"
expect "a caller with no pull_request trigger adds no names" "$dir/want-all" "$dir/got-push"

# A caller of the reusable workflow, local or remote, adds no name: its jobs are
# the gate's needs, and the gate is the one required check.
local_repo="$dir/local"
mkdir -p "$local_repo/.github/workflows"
cat > "$local_repo/.github/workflows/pr.yml" <<'EOF'
name: PR
on:
  pull_request:
jobs:
  checks:
    uses: ./.github/workflows/pr-checks.yml
EOF
: > "$dir/want-local"
names "$local_repo" > "$dir/got-local"
expect "a caller of the reusable workflow adds no name" "$dir/want-local" "$dir/got-local"

# A repository with no pull request workflow has no names.
empty="$dir/empty"
mkdir -p "$empty/.github/workflows"
: > "$dir/want-empty"
names "$empty" > "$dir/got-empty"
expect "a repository with no pull request workflow has no names" "$dir/want-empty" "$dir/got-empty"

# A root that is not a readable folder is refused with exit 2, naming it.
missing="$dir/no-such-root"
status=0
PR_CHECKS="$dir/pr-checks.yml" bash "$here/required_checks.sh" "$missing" dev > "$dir/out" 2> "$dir/err" || status=$?
if [ "$status" = 2 ] && grep -F "$missing" "$dir/err" > /dev/null; then
  ok "a missing root is refused with exit 2, naming it"
else
  fail "a missing root: wanted exit 2 naming $missing, got $status: $(cat "$dir/err")"
fi

# A gate whose name ends with the base branch's expression is required under
# the name of the branch asked for; the same tree gives each branch its own.
based="$dir/based"
mkdir -p "$based/.github/workflows"
cat > "$based/.github/workflows/ci.yml" <<'YAML'
name: Checks
on:
  pull_request:
  schedule:
    - cron: '1 1 * * 1'
jobs:
  gate:
    name: "gate: Checks${{ github.event.pull_request.draft && ', a draft: no row ran' || (github.base_ref && format(' into {0}', github.base_ref) || '') }}"
    steps:
      - run: echo gate
YAML
for branch in dev prod release/1.x; do
  echo "gate: Checks into $branch" > "$dir/want-based"
  names "$based" "$branch" > "$dir/got-based"
  expect "a gate named with the base branch is required as 'gate: Checks into $branch'" "$dir/want-based" "$dir/got-based"
done

# Any other expression in a gate's name is refused: the tree cannot say what
# the job is called on a pull request.
sed -i.bak 's/github.base_ref) || /github.base_ref) \&\& /' "$based/.github/workflows/ci.yml"
status=0
names "$based" dev > "$dir/out" 2> "$dir/err" || status=$?
if [ "$status" = 1 ] && grep -F "holds an expression other than the base branch's" "$dir/err" > /dev/null; then
  ok "a gate name with another expression is refused"
else
  fail "another expression: wanted exit 1 and the reason, got $status: $(cat "$dir/err")"
fi

# No base branch is refused with the usage line.
status=0
bash "$here/required_checks.sh" "$repo" > "$dir/out" 2> "$dir/err" || status=$?
if [ "$status" = 2 ] && grep -F "usage: required_checks.sh <root> <base branch>" "$dir/err" > /dev/null; then
  ok "no base branch is refused with the usage line"
else
  fail "no base branch: wanted exit 2 and the usage line, got $status: $(cat "$dir/err")"
fi

# The strangers' workflow runs on pull_request_target, and its gate is required
# beside the others.
target="$dir/target"
mkdir -p "$target/.github/workflows"
cat > "$target/.github/workflows/strangers.yml" <<'YAML'
name: A stranger's key rows
on:
  pull_request_target:
    branches: [main]
jobs:
  gate:
    name: "gate: A stranger's key rows${{ github.event.pull_request.draft && ', a draft: no row ran' || (github.base_ref && format(' into {0}', github.base_ref) || '') }}"
    steps:
      - run: echo gate
YAML
echo "gate: A stranger's key rows into main" > "$dir/want-target"
names "$target" main > "$dir/got-target"
expect "the gate of a pull_request_target workflow is required too" "$dir/want-target" "$dir/got-target"

echo "required_checks_test: all cases pass"
