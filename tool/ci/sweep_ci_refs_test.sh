#!/usr/bin/env bash
# Proves sweep_ci_refs.sh offline: a stub gh answers the latest release and a
# throwaway repository holds versioned whuppi/ci refs beside a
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

# --- the package's tool/ci_tool.sh moves with the pin ------------------------------

# A "whuppi/ci" whose tag v7.0.0 holds a tool/ci_tool.sh of its own.
upstream="$dir/upstream"
git init -q "$upstream"
mkdir -p "$upstream/tool"
printf '#!/usr/bin/env bash\n# ci_tool of v7.0.0\n' > "$upstream/tool/ci_tool.sh"
git -C "$upstream" add -A
git -C "$upstream" -c user.name=t -c user.email=t@example.invalid commit -qm seven
git -C "$upstream" tag v7.0.0
git -C "$upstream" checkout -q --detach v7.0.0
url="file://$upstream"

fresh() {  # a package pinned to v2.11.0; $1 = "with" commits an older tool/ci_tool.sh
  rm -rf "$repo"
  mkdir -p "$repo/.github/workflows" "$repo/tool"
  printf 'jobs:\n  a:\n    uses: whuppi/ci/.github/workflows/pr-checks.yml@v2.11.0\n' > "$repo/.github/workflows/ci.yml"
  [ "$1" != with ] || printf '#!/usr/bin/env bash\n# ci_tool of v2.11.0\n' > "$repo/tool/ci_tool.sh"
  (cd "$repo" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm init)
}
checked() { (cd "$repo" && CI_CHECKOUT="$upstream" bash "$here/check_ci_tool.sh") > "$dir/check" 2>&1; }

fresh with
! checked || fail "the older copy already passed: $(cat "$dir/check")"
run STUB_TAG=v7.0.0 CI_TOOL_URL="$url"
[ "$status" = 0 ] || fail "the sweep with a copy exited $status: $(cat "$dir/out")"
grep -F '@v7.0.0' "$repo/.github/workflows/ci.yml" > /dev/null || fail "the pin did not move"
checked || fail "check_ci_tool.sh fails on the swept package: $(cat "$dir/check")"
[ -z "$(git -C "$repo" diff --name-only)" ] || fail "the copy was left unstaged"
[ -x "$repo/tool/ci_tool.sh" ] || [ ! -x "$upstream/tool/ci_tool.sh" ] || fail "the copy lost its mode"
ok "the sweep moves the pin and the package's tool/ci_tool.sh of the new tag, staged together"

fresh with
printf 'jobs:\n  a:\n    uses: whuppi/ci/.github/workflows/pr-checks.yml@v7.0.0\n' > "$repo/.github/workflows/ci.yml"
(cd "$repo" && git -c user.name=t -c user.email=t@example.invalid commit -qam at-latest)
run STUB_TAG=v7.0.0 CI_TOOL_URL="$url"
grep -F '# ci_tool of v2.11.0' "$repo/tool/ci_tool.sh" > /dev/null || fail "the file moved though the pin did not"
ok "a pin that stays leaves tool/ci_tool.sh as it is"

fresh without
run STUB_TAG=v7.0.0 CI_TOOL_URL="$url"
[ "$status" = 0 ] || fail "a package without the file exited $status: $(cat "$dir/out")"
[ ! -e "$repo/tool/ci_tool.sh" ] || fail "a tool/ci_tool.sh was made"
grep -F 'no tool/ci_tool.sh here' "$dir/out" > /dev/null || fail "the run does not say there is no file: $(cat "$dir/out")"
ok "a package without tool/ci_tool.sh gets none, and the run says so"

fresh with
run STUB_TAG=v7.0.0 CI_TOOL_URL="file://$dir/nowhere"
[ "$status" != 0 ] || fail "an unreachable tree passed: $(cat "$dir/out")"
grep -F '@v2.11.0' "$repo/.github/workflows/ci.yml" > /dev/null || fail "the pin moved without the file"
grep -F '# ci_tool of v2.11.0' "$repo/tool/ci_tool.sh" > /dev/null || fail "the file changed on a failure"
ok "a tag whose tree cannot be had fails the sweep and the pin does not move"

echo "sweep_ci_refs_test: all cases pass"
