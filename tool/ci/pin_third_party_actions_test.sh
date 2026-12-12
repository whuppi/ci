#!/usr/bin/env bash
# Proves pin_third_party_actions.sh offline: the script runs from a fake
# whuppi/ci tree whose tool/versions.env holds the pin, and stub go and pinact
# stand in the PATH. Covers: the module path carries the pinned major and
# pinact runs with --update, the exclude and every workflow and composite
# file; a pinact rewrite is staged; no files under .github says so and calls
# nothing; a versions.env without the pin fails before go runs. Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# fake whuppi/ci tree holding the script and its versions.env
mkdir -p "$dir/ci/tool/ci"
cp "$here/pin_third_party_actions.sh" "$dir/ci/tool/ci/"

mkdir -p "$dir/bin"
cat > "$dir/bin/go" <<'STUB'
#!/usr/bin/env bash
echo "go $*" >> "$CALLS"
[ "$1" = env ] && printf '%s\n' "$GOPATH_FAKE"
exit 0
STUB
cat > "$dir/bin/pinact" <<'STUB'
#!/usr/bin/env bash
echo "pinact $*" >> "$CALLS"
[ "${STUB_PINACT_FAIL:-0}" = 1 ] && exit 1
# rewrite the first file argument, as a pin does
shift 4
printf '# pinned\n' >> "$1"
STUB
chmod +x "$dir/bin/go" "$dir/bin/pinact"

repo=$(mktemp -d)
trap 'rm -rf "$dir" "$repo"' EXIT
make_repo() {
  mkdir -p "$repo/.github/workflows" "$repo/.github/actions/one"
  printf 'jobs: {}\n' > "$repo/.github/workflows/ci.yml"
  printf 'runs: {}\n' > "$repo/.github/actions/one/action.yml"
  (
    cd "$repo" && git init -q && git add -A &&
      git -c user.name=t -c user.email=t@example.invalid commit -q -m init
  )
}

run() {  # run [VAR=value ...]; status in $status
  : > "$dir/calls"
  status=0
  (cd "$repo" && env CALLS="$dir/calls" PATH="$dir/bin:$PATH" GOPATH_FAKE="$dir/gopath" \
    GITHUB_TOKEN=x "$@" bash "$dir/ci/tool/ci/pin_third_party_actions.sh") > "$dir/out" 2>&1 || status=$?
}

# the fixture is named versions.env because that is the file the script reads
pinfile="$dir/ci/tool/versions.env"
printf 'PINACT_VERSION="5.0.2"\n' > "$pinfile"
make_repo
run
[ "$status" = 0 ] || fail "a normal run exited $status: $(cat "$dir/out")"
grep -F "go install github.com/suzuki-shunsuke/pinact/v5/cmd/pinact@v5.0.2" "$dir/calls" > /dev/null || fail "the module path drifted: $(cat "$dir/calls")"
grep -F "pinact run --update --exclude ^whuppi/ci/ .github/workflows/ci.yml .github/actions/one/action.yml" "$dir/calls" > /dev/null || fail "pinact was not called on every file: $(cat "$dir/calls")"
diff <(git -C "$repo" diff --cached --name-only) <(printf '.github/workflows/ci.yml\n') > /dev/null || fail "the rewritten file was not staged: $(git -C "$repo" status --porcelain)"
ok "the module path carries the pinned major and pinact sweeps workflows and composites, staging what it rewrote"

rm -rf "$repo" && make_repo
printf 'OTHER="x"\n' > "$pinfile"
run
[ "$status" = 1 ] || fail "a missing pin exited $status"
grep -F "PINACT_VERSION missing from versions.env" "$dir/out" > /dev/null || fail "no message: $(cat "$dir/out")"
[ ! -s "$dir/calls" ] || fail "go ran without a pin: $(cat "$dir/calls")"
ok "a versions.env without the pin fails before go runs"

printf 'PINACT_VERSION="5.0.2"\n' > "$pinfile"
rm -rf "$repo" && mkdir -p "$repo"
(
  cd "$repo" && git init -q &&
  git -c user.name=t -c user.email=t@example.invalid commit -q -m empty --allow-empty
)
run
[ "$status" = 0 ] || fail "no files exited $status: $(cat "$dir/out")"
grep -F "No workflow/composite files — nothing to pin." "$dir/out" > /dev/null || fail "no note: $(cat "$dir/out")"
if grep -F -- "pinact run" "$dir/calls" > /dev/null; then fail "pinact ran with no files"; fi
ok "no files under .github says so and calls nothing"

rm -rf "$repo" && make_repo
run STUB_PINACT_FAIL=1
[ "$status" != 0 ] || fail "a failed pinact ended well"
ok "a failing pinact ends the run"

echo "pin_third_party_actions_test: all cases pass"
