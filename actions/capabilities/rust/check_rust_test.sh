#!/usr/bin/env bash
# Proves check_rust.sh offline, in a throwaway git repository with stubs for
# rustc and cargo.
#
# The check decides one thing: the machine and the build are what the capability
# promised. Covers: all right passes, and the build ran with the settings file's
# CARGO_INCREMENTAL; another rustc fails and names the pin; an engine folder git
# does not know fails; another revision than the capability reported fails; a
# settings file without CARGO_INCREMENTAL=0 fails, and so does an environment
# without it when there is no file; a target folder file that holds another
# folder or is missing fails; a build that fails, and a build that leaves no
# artifact of the engine's name, fail.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin" "$dir/pkg/vendor/engine" "$dir/home/.selfcheck"
printf 'RUST_VERSION="1.90.0"\n' > "$dir/pins.env"
printf '[package]\nname = "fixture_engine"\n' > "$dir/pkg/vendor/engine/Cargo.toml"
(
  cd "$dir/pkg"
  git init -q .
  git add -f vendor
  git -c user.name=t -c user.email=t@example.invalid commit -q -m fixture
)
rev="$(git -C "$dir/pkg" rev-parse HEAD:vendor/engine)"
printf 'export CARGO_INCREMENTAL=0\nexport CARGO_NET_RETRY=10\n' > "$dir/env-good.sh"
printf 'export CARGO_NET_RETRY=10\n' > "$dir/env-bad.sh"
printf '%s\n' "$dir/pkg/vendor/engine/target" > "$dir/home/.selfcheck/target-dir"

# The stubs: rustc prints its version; cargo records the CARGO_INCREMENTAL it
# ran with, leaves an artifact and fails when STUB_CARGO_FAIL is set.
cat > "$dir/bin/rustc" <<'STUB'
#!/usr/bin/env bash
echo "rustc ${STUB_RUSTC:-1.90.0} (abc 2026-01-01)"
STUB
cat > "$dir/bin/cargo" <<'STUB'
#!/usr/bin/env bash
[ -z "${STUB_CARGO_FAIL:-}" ] || exit 101
echo "${CARGO_INCREMENTAL-unset}" > "$STUB_RECORD"
target="$(dirname "$3")/target/debug"
mkdir -p "$target"
echo artifact > "$target/${STUB_ARTIFACT:-libfixture_engine.rlib}"
STUB
chmod +x "$dir/bin/rustc" "$dir/bin/cargo"

# run <VAR=value>...: sets $status; output in $dir/out, $dir/err. The defaults
# are an all-right machine, and a later assignment wins.
run() {
  rm -rf "$dir/pkg/vendor/engine/target" "$dir/record"
  status=0
  (
    cd "$dir/pkg"
    env -i PATH="$dir/bin:$PATH" HOME="$dir/home" STUB_RECORD="$dir/record" \
      RUST_ENV_FILE="$dir/env-good.sh" RUST_TARGET_DIR_FILE=.selfcheck/target-dir \
      RUST_ENGINE_GLOB=fixture_engine RUST_ENGINE_REV="$rev" RUST_PINS="$dir/pins.env" "$@" \
      bash "$here/check_rust.sh"
  ) > "$dir/out" 2> "$dir/err" || status=$?
}

expect_error() {  # <case> <words the error must hold>
  [ "$status" = 1 ] || fail "$1 exited $status, expected 1: $(cat "$dir/err")"
  grep -F "::error::rust: $2" "$dir/err" > /dev/null || fail "$1: the error lacks '$2': $(cat "$dir/err")"
}

run
[ "$status" = 0 ] || fail "an all-right machine exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/record")" = 0 ] || fail "the build did not run with the settings file: $(cat "$dir/record")"
ok "the pinned toolchain, settings, target folder and a build pass, and the build read the settings file"

run STUB_RUSTC=1.89.0
expect_error "another rustc" "rustc is not the pinned 1.90.0: 1.89.0"
ok "another rustc fails, naming the pin and what ran"

run RUST_VENDOR_PATH=vendor/missing
expect_error "an unknown engine folder" "git has no revision for vendor/missing"
ok "an engine folder git does not know fails"

run RUST_ENGINE_REV=0000000000000000000000000000000000000000
expect_error "another revision" "the engine revision is $rev, the capability reported 0000000000000000000000000000000000000000"
ok "a revision other than the capability reported fails"

run RUST_ENV_FILE="$dir/env-bad.sh"
expect_error "settings without CARGO_INCREMENTAL" "$dir/env-bad.sh has no 'export CARGO_INCREMENTAL=0'"
ok "a settings file without CARGO_INCREMENTAL=0 fails"

run RUST_ENV_FILE="$dir/no-such-file.sh"
expect_error "a missing settings file" "the settings file $dir/no-such-file.sh does not exist"
ok "a missing settings file fails"

run RUST_ENV_FILE= CARGO_INCREMENTAL=0
[ "$status" = 0 ] || fail "settings from the environment exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/record")" = 0 ] || fail "the build did not see the environment's setting"
ok "with no settings file the environment's CARGO_INCREMENTAL=0 passes"

run RUST_ENV_FILE=
expect_error "no settings at all" "CARGO_INCREMENTAL is '' in the environment, wanted 0"
ok "no settings file and no CARGO_INCREMENTAL in the environment fails"

printf '%s\n' "$dir/elsewhere/target" > "$dir/home/.selfcheck/target-dir"
run
expect_error "another target folder" "the target folder file holds $dir/elsewhere/target, wanted $dir/pkg/vendor/engine/target"
printf '%s\n' "$dir/pkg/vendor/engine/target" > "$dir/home/.selfcheck/target-dir"
ok "a target folder file that names another folder fails"

run RUST_TARGET_DIR_FILE=.selfcheck/none
expect_error "no target folder file" "no target folder file at $dir/home/.selfcheck/none"
ok "a missing target folder file fails"

run STUB_CARGO_FAIL=1
expect_error "a failed build" "cargo build of vendor/engine failed"
ok "a build that fails fails the check"

run STUB_ARTIFACT=libother.rlib
expect_error "no engine artifact" "the build left no artifact named *fixture_engine* under vendor/engine/target"
ok "a build that leaves no artifact of the engine's name fails"

echo "check_rust_test: all cases pass"
