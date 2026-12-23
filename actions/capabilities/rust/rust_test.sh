#!/usr/bin/env bash
# Proves rust.sh offline, phase by phase. A throwaway git repository with two
# vendored crate folders stands in for a package's checkout; stubs stand in for
# rustup, rustc and cargo. Nothing is installed and nothing reaches a network.
#
# The cache keys and path lists are the identity of every cache this capability
# fills: a character that moves makes every archive unreachable and throws the
# caches of every package away without an error. So every value the script
# computes for a key or a path list is written out in full below, against the
# value the capability produced before its logic became a script.
#
# Covers: revisions (the output lines for two vendor paths, the refusals of a
# path that is absolute, climbs, holds odd characters, has no git revision or
# is missing, and of an empty family with the cache on), toolchain (the rustup
# calls and the target list), target-dir (the file and its refusals),
# target-key (key, fallback and paths for an engine family and a cache family),
# drop-path-packages (cargo's own list decides which fingerprints go; a cargo
# failure stops the job), drop-fingerprints (a library that is gone or empty),
# restored-artifacts (the log line), pin-mtimes (what is pinned, what is not),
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
# cargo metadata: the engine's resolved set lists the engine, the tool and a
# registry crate (serde, which has a source); a workspace lists its members.
# CARGO_FAIL=resolve|members|empty makes one of the calls fail or list nothing.
cat > "$dir/bin/cargo" <<'STUB'
#!/usr/bin/env bash
echo "cargo $*" >> "$ORDER_LOG"
case "$*" in
  *"--no-deps"*"vendor/engine/Cargo.toml"*)
    [ "${CARGO_FAIL:-}" != members ] || exit 1
    [ "${CARGO_FAIL:-}" != empty ] || { echo '{"packages":[]}'; exit 0; }
    echo '{"packages":[{"name":"engine","source":null}]}' ;;
  *"--no-deps"*"vendor/tool/Cargo.toml"*)
    echo '{"packages":[{"name":"tool","source":null}]}' ;;
  *"--locked"*"vendor/engine/Cargo.toml"*)
    [ "${CARGO_FAIL:-}" != resolve ] || exit 1
    echo '{"packages":[{"name":"engine","source":null},{"name":"tool","source":null},{"name":"serde","source":"registry+https://github.com/rust-lang/crates.io-index"}]}' ;;
  *) echo "stub cargo: unknown call $*" >&2; exit 2 ;;
esac
STUB
chmod +x "$dir/bin/rustup" "$dir/bin/rustc" "$dir/bin/cargo"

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

paths_out="vendor/engine/target
vendor/tool/target
~/.cargo/registry/index
~/.cargo/registry/cache
~/.cargo/git/db"
run 0 revisions INPUTS_VENDOR_PATHS="$paths_in" INPUTS_CACHE=true FAMILY=fam
same "$dir/result" "engine-rev=$engine_rev
revs=$revs
workspaces<<__RESULT_workspaces__
vendor/engine -> target
vendor/tool -> target
__RESULT_workspaces__
paths<<__RESULT_paths__
$paths_out
__RESULT_paths__"
ok "revisions: engine-rev, revs in vendor-paths order, the workspaces and the paths, in the exact lines and heredoc delimiters"

run 0 revisions INPUTS_VENDOR_PATHS="$paths_in" INPUTS_CACHE=false FAMILY=
has "$dir/result" "revs=$revs"
ok "revisions: an empty family is allowed when the cache is off"
run 1 revisions INPUTS_VENDOR_PATHS="$paths_in" INPUTS_CACHE=true FAMILY=
has "$dir/out" "::error::rust: cache is on and neither cache-key nor engine-key is set; an empty family would share one archive between unrelated rows"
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

# --- target-key ----------------------------------------------------------

keypaths="$paths_out"
run 0 target-key FAMILY=engine-fam REVS="$revs" PATHS="$keypaths" HASHES=abc123 RUNNER_OS=Linux RUNNER_ARCH=X64
same "$dir/result" "key=engine-fam-Linux-X64-$revs-abc123
fallback=engine-fam-Linux-X64-latest
paths<<__RESULT_paths__
$keypaths
__RESULT_paths__"
ok "target-key: the engine family's key, fallback and paths"
run 0 target-key FAMILY=cache-fam REVS="$revs" PATHS="$keypaths" HASHES=abc123 RUNNER_OS=macOS RUNNER_ARCH=ARM64
same "$dir/result" "key=cache-fam-macOS-ARM64-$revs-abc123
fallback=cache-fam-macOS-ARM64-latest
paths<<__RESULT_paths__
$keypaths
__RESULT_paths__"
ok "target-key: the cache family's key and fallback on another system"

# --- drop-path-packages --------------------------------------------------

fp="$dir/pkg/vendor/engine/target/debug/.fingerprint"
mkdir -p "$fp/engine-aaa" "$fp/tool-bbb" "$fp/serde-ccc" "$fp/other-ddd" "$dir/pkg/vendor/tool/target/debug/.fingerprint/tool-eee"
run 0 drop-path-packages INPUTS_VENDOR_PATHS="$paths_in" INPUTS_VENDOR_ROOT=vendor
[ ! -e "$fp/engine-aaa" ] && [ ! -e "$fp/tool-bbb" ] && [ ! -e "$dir/pkg/vendor/tool/target/debug/.fingerprint/tool-eee" ] || fail "a path package's fingerprint was kept"
[ -d "$fp/serde-ccc" ] && [ -d "$fp/other-ddd" ] || fail "a registry crate's fingerprint was dropped"
same "$dir/out" "fallback restore: 3 fingerprints of path packages dropped (2 packages); they rebuild"
has "$dir/order" "cargo metadata --format-version 1 --locked --manifest-path vendor/engine/Cargo.toml"
has "$dir/order" "cargo metadata --no-deps --format-version 1 --manifest-path vendor/tool/Cargo.toml"
ok "drop-path-packages: the set is cargo's own: the engine's path packages and every workspace member go, a registry crate stays"
mkdir -p "$fp/engine-aaa"
run 1 drop-path-packages INPUTS_VENDOR_PATHS="$paths_in" INPUTS_VENDOR_ROOT=vendor CARGO_FAIL=resolve
has "$dir/out" "::error::rust: cargo metadata failed for vendor/engine"
[ -d "$fp/engine-aaa" ] || fail "a fingerprint was dropped after cargo failed"
run 1 drop-path-packages INPUTS_VENDOR_PATHS="$paths_in" INPUTS_VENDOR_ROOT=vendor CARGO_FAIL=members
has "$dir/out" "::error::rust: cargo metadata --no-deps failed in vendor/engine"
run 1 drop-path-packages INPUTS_VENDOR_PATHS="$paths_in" INPUTS_VENDOR_ROOT=vendor CARGO_FAIL=empty
has "$dir/out" "::error::rust: cargo metadata listed no package in vendor/engine"
ok "drop-path-packages: a cargo failure, or a workspace with no package, stops the job and drops nothing"

# --- drop-fingerprints ---------------------------------------------------

rm -rf "$dir/pkg/vendor/engine/target" "$dir/pkg/vendor/tool/target"
prof="$dir/pkg/vendor/engine/target/debug"
mkdir -p "$prof/.fingerprint/good-aa" "$prof/.fingerprint/empty-bb" "$prof/.fingerprint/gone-cc" "$prof/deps"
for u in good-aa empty-bb gone-cc; do echo "{}" > "$prof/.fingerprint/$u/lib-${u%-*}"; echo "{}" > "$prof/.fingerprint/$u/lib-${u%-*}.json"; done
echo "x" > "$prof/deps/libgood-aa.rlib"; echo "x" > "$prof/deps/libgood-aa.rmeta"
: > "$prof/deps/libempty-bb.rlib"
run 0 drop-fingerprints INPUTS_VENDOR_ROOT=vendor
[ -d "$prof/.fingerprint/good-aa" ] || fail "a fingerprint with its library was dropped"
[ ! -e "$prof/.fingerprint/empty-bb" ] || fail "a fingerprint with an empty library was kept"
[ ! -e "$prof/.fingerprint/gone-cc" ] || fail "a fingerprint with no library was kept"
same "$dir/out" "library fingerprints dropped for a missing or empty library: 2"
ok "drop-fingerprints: a fingerprint whose library is gone or empty is dropped, one with its library stays"

# --- restored-artifacts --------------------------------------------------

rm -rf "$dir/pkg/vendor/engine/target"
t="$dir/pkg/vendor/engine/target/aarch64-linux-android/release"
mkdir -p "$t/deps" "$t/.fingerprint/eng-111" "$t/.fingerprint/eng-222" "$t/.fingerprint/dep-333"
: > "$t/deps/libeng.so"; : > "$t/deps/libeng-aaa.rlib"; : > "$t/deps/libeng-bbb.rlib"; : > "$t/deps/libeng.a"; : > "$t/deps/libother.so"
run 0 restored-artifacts INPUTS_VENDOR_PATHS="$paths_in" INPUTS_ENGINE_GLOB=eng
same "$dir/out" "  aarch64-linux-android/release/: engine outputs=2 rlibs=2 fingerprints=2"
ok "restored-artifacts: the engine outputs, rlibs and fingerprints are counted per target triple"

# --- pin-mtimes ----------------------------------------------------------

rm -rf "$dir/pkg/vendor/engine/target"
mkdir -p "$dir/pkg/vendor/engine/target/debug"
echo "x" > "$dir/pkg/vendor/engine/target/debug/Cargo.toml"
run 0 pin-mtimes INPUTS_VENDOR_ROOT=vendor
same "$dir/out" "vendor mtimes pinned (Cargo.toml newest)"
v="$dir/pkg/vendor"
[ ! "$v/engine/src/lib.rs" -nt "$v/tool/src/lib.rs" ] && [ ! "$v/tool/src/lib.rs" -nt "$v/engine/src/lib.rs" ] || fail "two sources have different mtimes"
[ ! "$v/engine/Cargo.lock" -nt "$v/engine/src/lib.rs" ] || fail "a source is newer than another"
[ "$v/engine/Cargo.toml" -nt "$v/engine/src/lib.rs" ] && [ "$v/tool/Cargo.toml" -nt "$v/tool/src/lib.rs" ] || fail "a Cargo.toml is not newer than the sources"
[ "$v/engine/target/debug/Cargo.toml" -nt "$v/engine/Cargo.toml" ] || fail "a file under target/ was pinned"
ok "pin-mtimes: sources share one old mtime, each Cargo.toml is newer, a file under target/ is left alone"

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
