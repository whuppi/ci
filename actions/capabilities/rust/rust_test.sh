#!/usr/bin/env bash
# Proves rust.sh offline, phase by phase. A throwaway git repository with two
# vendored crate folders stands in for a package's checkout; stubs stand in for
# rustup and rustc. Nothing is installed and nothing reaches a network.
#
# Covers: revisions (the output lines for two vendor paths, the refusals of a
# path that is absolute, climbs, holds odd characters, has no git revision or
# is missing, and of an empty family with the cache on), toolchain (the rustup
# calls and the target list), target-dir (the file and its refusals),
# crates (the slot, a key that follows the lock files and the Rust pin and nothing
# else, and paths with no target folder in them),
# cache-hit (the result of a restore, and none when no cache ran) and cargo-env
# (the file and its line).
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
bash_bin=$(command -v bash)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The tree ids git gives the two crate folders below: fixed by their content.
engine_rev=761f1be0c18d8eac9e8af36a845845466c8d20a0
tool_rev=82fdbeed940be7d7eb63aefcbdbeb0d6ff319ff6
revs="$engine_rev-$tool_rev"

# --- the checkout and the stubs ------------------------------------------

mkdir -p "$dir/bin" "$dir/pkg" "$dir/home"
(
  cd "$dir/pkg"
  git init -q .
  mkdir -p vendor/engine/src vendor/tool/src tool
  printf '[package]\nname = "engine"\nversion = "0.1.0"\n' > vendor/engine/Cargo.toml
  printf '# lock\n' > vendor/engine/Cargo.lock
  printf 'pub fn engine() {}\n' > vendor/engine/src/lib.rs
  printf '[package]\nname = "tool"\nversion = "0.1.0"\n' > vendor/tool/Cargo.toml
  printf 'pub fn tool() {}\n' > vendor/tool/src/lib.rs
  git add -A
  GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t git commit -q -m fixture
)
# The caller's pin file, copied in whole (a script never writes versions.env).
printf 'RUST_VERSION="1.90.0"\n' > "$dir/pins"
cp "$dir/pins" "$dir/pkg/tool/versions.env"
[ "$(git -C "$dir/pkg" rev-parse HEAD:vendor/engine)" = "$engine_rev" ] || fail "the fixture's engine folder has another tree id"
[ "$(git -C "$dir/pkg" rev-parse HEAD:vendor/tool)" = "$tool_rev" ] || fail "the fixture's tool folder has another tree id"

cat > "$dir/bin/rustup" <<'STUB'
#!/usr/bin/env bash
echo "rustup $*" >> "$ORDER_LOG"
STUB
cat > "$dir/bin/rustc" <<'STUB'
#!/usr/bin/env bash
echo "rustc 1.90.0 (stub)"
STUB
chmod +x "$dir/bin/rustup" "$dir/bin/rustc"

# --- running the script --------------------------------------------------

# run <expected exit> <phase> [VAR=value...]: runs rust.sh <phase> in the
# checkout; output in $dir/out, the order log in $dir/order, the result file in
# $dir/result.
run() {
  local want="$1" phase="$2" got=0
  shift 2
  : > "$dir/order"; : > "$dir/out"; rm -f "$dir/result"
  (
    cd "$dir/pkg"
    env ORDER_LOG="$dir/order" RESULT_FILE="$dir/result" HOME="$dir/home" GITHUB_WORKSPACE="$dir/pkg" \
      RUNNER_TEMP="$dir/rt" PATH="$dir/bin:$PATH" "$@" \
      "$bash_bin" "$here/rust.sh" "$phase"
  ) > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$phase: exit $got, expected $want"; fi
}

# same <file> <expected text>: the file holds exactly the text.
same() {
  if [ "$(cat "$1")" != "$2" ]; then
    echo "--- expected" >&2; printf '%s\n' "$2" >&2; echo "--- got" >&2; cat "$1" >&2
    fail "$1 differs"
  fi
}
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

mkdir -p "$dir/rt"
paths_in="vendor/engine
vendor/tool"

# --- revisions -----------------------------------------------------------

run 0 revisions INPUTS_VENDOR_PATHS="$paths_in" INPUTS_CACHE=true FAMILY=fam
same "$dir/result" "engine-rev=$engine_rev
revs=$revs"
ok "revisions: engine-rev, and revs in vendor-paths order"

run 0 revisions INPUTS_VENDOR_PATHS="$paths_in" INPUTS_CACHE=false FAMILY=
has "$dir/result" "revs=$revs"
ok "revisions: an empty family is allowed when the cache is off"
run 1 revisions INPUTS_VENDOR_PATHS="$paths_in" INPUTS_CACHE=true FAMILY=
has "$dir/out" "::error::rust: cache is on and cache-key is not set; an empty family would share one archive between unrelated rows"
ok "revisions: the cache on with an empty family is refused"

for bad in /abs/path vendor/../x 'vendor/a$b'; do
  run 1 revisions INPUTS_VENDOR_PATHS="$bad" INPUTS_CACHE=false FAMILY=
  has "$dir/out" "::error::rust: vendor path '$bad' must be relative, with letters, digits and ._/- only"
done
run 1 revisions INPUTS_VENDOR_PATHS="vendor/missing" INPUTS_CACHE=false FAMILY=
has "$dir/out" "::error::rust: git has no revision for vendor path 'vendor/missing'"
run 1 revisions INPUTS_VENDOR_PATHS="" INPUTS_CACHE=false FAMILY=
has "$dir/out" "::error::rust: vendor-paths is empty"
ok "revisions: an absolute path, a climbing path, odd characters, a path git cannot resolve and an empty list are each refused with their message"

run 0 revisions INPUTS_VENDOR_PATHS="vendor/engine  vendor/tool" INPUTS_CACHE=true FAMILY=fam
has "$dir/result" "revs=$revs"
has "$dir/result" "engine-rev=$engine_rev"
run 0 target-dir INPUTS_TARGET_DIR_FILE=".config/engine/target-dir" INPUTS_VENDOR_PATHS="vendor/engine vendor/tool"
same "$dir/home/.config/engine/target-dir" "$dir/pkg/vendor/engine/target"
ok "vendor paths separated by spaces are each a path, and the first is the engine"

# --- toolchain -----------------------------------------------------------

run 0 toolchain INPUTS_TARGETS="aarch64-linux-android,x86_64-linux-android armv7-linux-androideabi"
same "$dir/order" "rustup toolchain install 1.90.0 --profile minimal --no-self-update
rustup default 1.90.0
rustup target add aarch64-linux-android
rustup target add x86_64-linux-android
rustup target add armv7-linux-androideabi"
same "$dir/out" "rustc 1.90.0 (stub)"
ok "toolchain: the pinned version is installed and made the default, each comma- or space-separated target is added, the rustc version is printed"
run 0 toolchain INPUTS_TARGETS=""
[ "$(wc -l < "$dir/order" | tr -d ' ')" = 2 ] || { cat "$dir/order" >&2; fail "an empty target list added something"; }
ok "toolchain: an empty target list adds none"

# --- target-dir ----------------------------------------------------------

run 0 target-dir INPUTS_TARGET_DIR_FILE=".config/engine/target-dir" INPUTS_VENDOR_PATHS="$paths_in"
same "$dir/home/.config/engine/target-dir" "$dir/pkg/vendor/engine/target"
same "$dir/out" "cargo target dir: $dir/pkg/vendor/engine/target"
same "$dir/result" "target-dir-file=.config/engine/target-dir"
ok "target-dir: the engine's target folder is written under HOME, its file's name reaches the make target, and it is logged"
for bad in /abs/file ../up "has space"; do
  run 1 target-dir INPUTS_TARGET_DIR_FILE="$bad" INPUTS_VENDOR_PATHS="$paths_in"
  has "$dir/out" "::error::rust: target-dir-file '$bad' must be relative to HOME, with letters, digits and ._/- only"
done
ok "target-dir: an absolute path, a climbing path and odd characters are refused"

# --- crates --------------------------------------------------------------

crates() { run 0 crates INPUTS_VENDOR_PATHS="$paths_in" FAMILY=fam RUNNER_OS=macOS RUNNER_ARCH=ARM64; }
key_now() { crates; sed -n 's/^key=//p' "$dir/result"; }
key="$(key_now)"
same "$dir/result" "slot=crates-fam-macos-arm64
key=$key
paths<<__RESULT_paths__
~/.cargo/registry/index
~/.cargo/registry/cache
~/.cargo/git/db
__RESULT_paths__"
ok "crates: the slot names the family and the system in lower case, and the paths hold what cargo downloads and no target folder"
echo '// edited' >> "$dir/pkg/vendor/engine/src/lib.rs"
mkdir -p "$dir/pkg/vendor/engine/target"; echo x > "$dir/pkg/vendor/engine/target/Cargo.lock"
[ "$(key_now)" = "$key" ] || fail "a source or a lock under target/ moved the key"
echo '# more' >> "$dir/pkg/vendor/engine/Cargo.lock"
second="$(key_now)"
[ "$second" != "$key" ] || fail "an edited lock file kept the key"
printf 'RUST_VERSION="1.91.0"\n' > "$dir/pins"
cp "$dir/pins" "$dir/pkg/tool/versions.env"
[ "$(key_now)" != "$second" ] || fail "another Rust kept the key"
ok "crates: the key follows the lock files and the Rust pin, and nothing else"

# --- cargo-env -----------------------------------------------------------

run 0 cargo-env
same "$dir/rt/cargo-env.sh" "export CARGO_INCREMENTAL=0
export CARGO_NET_RETRY=10
export CARGO_HTTP_MULTIPLEXING=false"
same "$dir/result" "env-file=$dir/rt/cargo-env.sh"
ok "cargo-env: the three export lines, in order, and the file's path as the result"

# --- cache-hit -----------------------------------------------------------

run 0 cache-hit INPUTS_CACHE_HIT=true
same "$dir/result" "cache-hit=true"
run 0 cache-hit INPUTS_CACHE_HIT=false
same "$dir/result" "cache-hit=false"
run 0 cache-hit
[ ! -e "$dir/result" ] || fail "no cache: a result was written: $(cat "$dir/result")"
run 0 cache-hit INPUTS_CACHE_HIT=
[ ! -e "$dir/result" ] || fail "an empty value: a result was written: $(cat "$dir/result")"
ok "cache-hit: the value of the restore that ran, and no result when no cache ran"

# --- usage ---------------------------------------------------------------

run 2 no-such-phase
has "$dir/out" "usage: rust.sh"
hasnt "$dir/order" "rustup"
ok "an unknown phase prints the usage and exits 2"
echo "rust_test: all cases pass"
