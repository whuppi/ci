#!/usr/bin/env bash
# Proves sweep_ci_refs.sh offline: a stub gh answers the latest release and a
# throwaway consumer repository holds versioned whuppi/ci refs beside a
# third-party pin. Covers: refs of every whuppi/ci path move to the latest
# release and the rewritten files are staged; @main refs are left; a tag that
# is not vN.N.N (empty, or crafted with a shell metacharacter) fails before
# any file is touched; no versioned refs says so and ends well. Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
printf '%s\n' "${STUB_TAG:-}"
STUB
chmod +x "$dir/bin/gh"

repo=$(mktemp -d)
trap 'rm -rf "$dir" "$repo"' EXIT
mkdir -p "$repo/.github/workflows" "$repo/.github/actions/one"
cat > "$repo/.github/workflows/ci.yml" <<'YML'
on: push
jobs:
  a:
    steps:
      - uses: whuppi/ci/actions/release-tool@v2.11.0
      - uses: whuppi/ci/.github/workflows/pr-checks.yml@v2.11.0
      - uses: actions/checkout@0000000000000000000000000000000000000000
      - uses: whuppi/ci/actions/capabilities/fvm@main
YML
cat > "$repo/.github/actions/one/action.yml" <<'YML'
runs:
  using: composite
  steps:
    - uses: whuppi/ci/actions/shared-pins@v1.0.0
YML
(
  cd "$repo" && git init -q && git add -A &&
    git -c user.name=t -c user.email=t@example.invalid commit -q -m init
)

run() {  # run [VAR=value ...]; status in $status
  : > "$dir/calls"
  status=0
  (cd "$repo" && env CALLS="$dir/calls" PATH="$dir/bin:$PATH" GH_TOKEN=x "$@" \
    bash "$here/sweep_ci_refs.sh") > "$dir/out" 2>&1 || status=$?
}

run STUB_TAG=v7.0.0
[ "$status" = 0 ] || fail "a sweep exited $status: $(cat "$dir/out")"
grep -F "whuppi/ci/actions/release-tool@v7.0.0" "$repo/.github/workflows/ci.yml" > /dev/null || fail "the action ref stayed: $(cat "$repo/.github/workflows/ci.yml")"
grep -F "whuppi/ci/.github/workflows/pr-checks.yml@v7.0.0" "$repo/.github/workflows/ci.yml" > /dev/null || fail "the workflow ref stayed"
grep -F "uses: actions/checkout@0000000000000000000000000000000000000000" "$repo/.github/workflows/ci.yml" > /dev/null || fail "a third-party pin moved"
grep -F "whuppi/ci/actions/capabilities/fvm@main" "$repo/.github/workflows/ci.yml" > /dev/null || fail "an @main ref moved"
grep -F "shared-pins@v7.0.0" "$repo/.github/actions/one/action.yml" > /dev/null || fail "the composite stayed: $(cat "$repo/.github/actions/one/action.yml")"
[ -z "$(git -C "$repo" diff --name-only)" ] || fail "a rewrite was left unstaged: $(git -C "$repo" status --porcelain)"
grep -F "swept 2 whuppi/ci ref file(s) → v7.0.0" "$dir/out" > /dev/null || fail "no count: $(cat "$dir/out")"
ok "every versioned whuppi/ci ref in workflows and composites moves to the latest release and is staged; @main and third-party refs are left"

git -C "$repo" checkout -q -- .
run STUB_TAG='v7.0.0` touch /tmp/sweep-pwned `'
[ "$status" = 1 ] || fail "a crafted tag exited $status"
grep -F "implausible whuppi/ci release tag" "$dir/out" > /dev/null || fail "no message: $(cat "$dir/out")"
git -C "$repo" diff --quiet || fail "a crafted tag changed a file"
ok "a tag that is not vN.N.N fails before any file is touched"

run STUB_TAG=
[ "$status" = 1 ] || fail "an empty tag exited $status"
ok "no latest release fails the same way"

run STUB_TAG=v8.0.0
[ "$status" = 0 ] || fail "the re-sweep exited $status"
grep -F "swept 2 whuppi/ci ref file(s) → v8.0.0" "$dir/out" > /dev/null || fail "a second sweep did not move: $(cat "$dir/out")"
ok "a ref already swept to another release is swept on, not left"

(
  cd "$repo" && git checkout -q -- . &&
  sed -e 's#@v8.0.0#@main#' -i.bak .github/workflows/ci.yml .github/actions/one/action.yml &&
  rm -f .github/workflows/*.bak .github/actions/one/*.bak &&
  git add -A && git -c user.name=t -c user.email=t@example.invalid commit -q -m mainrefs
)
run STUB_TAG=v7.0.0
[ "$status" = 0 ] || fail "the no-refs case exited $status: $(cat "$dir/out")"
grep -F "No versioned whuppi/ci refs found — nothing to sweep." "$dir/out" > /dev/null || fail "no note: $(cat "$dir/out")"
ok "no versioned refs says so and ends well"

echo "sweep_ci_refs_test: all cases pass"
