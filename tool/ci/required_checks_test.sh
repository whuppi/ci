#!/usr/bin/env bash
# Tests of required_checks.sh: fixture repositories in a temp folder, each
# with a fixed tree, and the names it prints compared line for line: the gates
# of the pull request workflows, and no name of a reusable workflow's job.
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
PR_CHECKS="$dir/pr-checks.yml" bash "$here/required_checks.sh" "$missing" > "$dir/out" 2> "$dir/err" || status=$?
if [ "$status" = 2 ] && grep -F "$missing" "$dir/err" > /dev/null; then
  ok "a missing root is refused with exit 2, naming it"
else
  fail "a missing root: wanted exit 2 naming $missing, got $status: $(cat "$dir/err")"
fi

echo "required_checks_test: all cases pass"
