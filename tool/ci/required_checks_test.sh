#!/usr/bin/env bash
# Tests of required_checks.sh: fixture repositories in a temp folder, each
# with a fixed tree, and the names it prints compared line for line. The
# reusable workflow comes from a fixture named by PR_CHECKS. Offline; needs yq
# and jq. Run by `make test-tools`.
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
  PR_CHECKS="$dir/pr-checks.yml" bash "$here/required_checks.sh" "$1"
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
name: CI
on:
  pull_request:
jobs:
  build:
    steps:
      - run: echo build
  gate-ci:
    name: "gate: CI"
    if: always()
    needs: [build]
    steps:
      - run: echo gate
  full:
    name: "gate: Full Test"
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
Pull request checks / Conventional Commit
Pull request checks / Required checks
Pull request checks / Workflow lint
gate: CI
gate: Full Test
EOF
names "$repo" > "$dir/got-all"
expect "every gate and every job of the called pr-checks, sorted" "$dir/want-all" "$dir/got-all"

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

# A caller with no name is named by its key; a local path to the reusable
# workflow is read the same way as a remote one.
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
cat > "$dir/want-local" <<'EOF'
checks / Conventional Commit
checks / Required checks
checks / Workflow lint
EOF
names "$local_repo" > "$dir/got-local"
expect "a caller with no name is named by its key" "$dir/want-local" "$dir/got-local"

# A caller of pr-checks with no reusable file to read fails.
status=0
PR_CHECKS="$dir/missing.yml" bash "$here/required_checks.sh" "$local_repo" > /dev/null 2> "$dir/err" || status=$?
[ "$status" = 1 ] || fail "a missing reusable file exits $status, expected 1"
grep -F "a workflow calls pr-checks.yml but $dir/missing.yml is not there" "$dir/err" > /dev/null \
  || fail "no message: $(cat "$dir/err")"
ok "a caller whose reusable file is missing fails with a message"

# A repository with no pull request workflow has no names.
empty="$dir/empty"
mkdir -p "$empty/.github/workflows"
: > "$dir/want-empty"
names "$empty" > "$dir/got-empty"
expect "a repository with no pull request workflow has no names" "$dir/want-empty" "$dir/got-empty"

echo "required_checks_test: all cases pass"
