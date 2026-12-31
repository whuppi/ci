#!/usr/bin/env bash
# Proves artifact_cache.sh offline. A throwaway git repository with two crate folders
# stands in for a package's checkout, and a stub stands in for make.
#
# The cache key is the identity of the artifact's cache: a character that moves
# makes every existing archive unreachable, and a missing input in it lets a
# stale artifact pass the build gate. So each key below is written out in full,
# against the value the capability produced before its logic became a script.
#
# Covers: key (one and two key paths, none, an empty file hash, the refusals of
# a name, a make word and a key path, and of a key path git cannot resolve) and
# build (every ready file present skips the build, one missing runs every make
# word in order, an empty ready list skips, a make that fails fails the step,
# and the cache's answer is written as a result)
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

mkdir -p "$dir/bin" "$dir/pkg"
(
  cd "$dir/pkg"
  git init -q .
  mkdir -p vendor/engine/src vendor/tool/src
  printf '[package]\nname = "engine"\nversion = "0.1.0"\n' > vendor/engine/Cargo.toml
  printf '# lock\n' > vendor/engine/Cargo.lock
  printf 'pub fn engine() {}\n' > vendor/engine/src/lib.rs
  printf '[package]\nname = "tool"\nversion = "0.1.0"\n' > vendor/tool/Cargo.toml
  printf 'pub fn tool() {}\n' > vendor/tool/src/lib.rs
  git add -A
  GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t git commit -q -m fixture
)
[ "$(git -C "$dir/pkg" rev-parse HEAD:vendor/engine)" = "$engine_rev" ] || fail "the fixture's engine folder has another tree id"
[ "$(git -C "$dir/pkg" rev-parse HEAD:vendor/tool)" = "$tool_rev" ] || fail "the fixture's tool folder has another tree id"

# make <words...>: logs each word on its own line; MAKE_FAIL makes it fail.
cat > "$dir/bin/make" <<'STUB'
#!/usr/bin/env bash
echo "make" >> "$ORDER_LOG"
for a in "$@"; do echo "  word: $a" >> "$ORDER_LOG"; done
[ -z "${MAKE_FAIL:-}" ] || exit 3
[ -n "${MAKE_LEAVES_OUT:-}" ] || touch out/missing.bin
STUB
chmod +x "$dir/bin/make"

# run <expected exit> <phase> [VAR=value...]: runs artifact_cache.sh <phase> in the
# checkout; output in $dir/out, the order log in $dir/order, the result in
# $dir/result.
run() {
  local want="$1" phase="$2" got=0
  shift 2
  : > "$dir/order"; : > "$dir/out"; rm -f "$dir/result"
  (
    cd "$dir/pkg"
    env ORDER_LOG="$dir/order" RESULT_FILE="$dir/result" RUNNER_OS=Linux RUNNER_ARCH=X64 \
      INPUTS_PATHS="out/*.bin" INPUTS_READY_FILES="out/a.bin" \
      PATH="$dir/bin:$PATH" "$@" \
      "$bash_bin" "$here/artifact_cache.sh" "$phase"
  ) > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$phase: exit $got, expected $want"; fi
}

same() {
  if [ "$(cat "$1")" != "$2" ]; then
    echo "--- expected" >&2; printf '%s\n' "$2" >&2; echo "--- got" >&2; cat "$1" >&2
    fail "$1 differs"
  fi
}
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

# --- key -----------------------------------------------------------------

# recipe_of <make words, one per line> [<paths>] [<ready files>]: the last part of the key.
recipe_of() { printf '%s\n--\n%s\n--\n%s\n--\n' "$1" "${2:-out/*.bin}" "${3:-out/a.bin}" | git hash-object --stdin | cut -c1-12; }
recipe="$(recipe_of build-a)"

two="vendor/engine
vendor/tool"
run 0 key INPUTS_NAME=native INPUTS_KEY_PATHS="$two" INPUTS_MAKE="build-a build-b" FILES_HASH=abc123
same "$dir/result" "key=native-Linux-X64-$engine_rev-$tool_rev-abc123-$(recipe_of "build-a
build-b")"
ok "key: the name, the system, each key path's revision in order, the file hash, then the recipe"

run 0 key INPUTS_NAME=native INPUTS_KEY_PATHS="" INPUTS_MAKE="build-a" FILES_HASH=abc123
same "$dir/result" "key=native-Linux-X64-abc123-$recipe"
run 0 key INPUTS_NAME=artifact-cache INPUTS_KEY_PATHS="vendor/tool" INPUTS_MAKE="build-a" FILES_HASH=
same "$dir/result" "key=artifact-cache-Linux-X64-$tool_rev--$recipe"
ok "key: no key paths adds no revision; an empty file hash leaves its place empty"

run 0 key INPUTS_NAME=native INPUTS_KEY_PATHS="" INPUTS_MAKE="build-a" FILES_HASH=h INPUTS_PATHS="out/*.bin out/b.json"
same "$dir/result" "key=native-Linux-X64-h-$(recipe_of build-a "out/*.bin
out/b.json")"
run 0 key INPUTS_NAME=native INPUTS_KEY_PATHS="" INPUTS_MAKE="build-a" FILES_HASH=h INPUTS_READY_FILES="out/b.bin"
same "$dir/result" "key=native-Linux-X64-h-$(recipe_of build-a "" out/b.bin)"
ok "key: another make word, cache path or ready file is another key, since the archive holds something else"

for bad in "" "has space" "a/b" 'a$b'; do
  run 1 key INPUTS_NAME="$bad" INPUTS_KEY_PATHS="" INPUTS_MAKE="build-a" FILES_HASH=h
  has "$dir/out" "::error::artifact-cache: name '$bad' must be letters, digits and ._- only"
done
ok "key: an empty name, a space, a slash and a dollar sign in the name are refused"

for bad in -j4 "a;b" 'x$y'; do
  run 1 key INPUTS_NAME=native INPUTS_KEY_PATHS="" INPUTS_MAKE="build-a $bad" FILES_HASH=h
  has "$dir/out" "::error::artifact-cache: make word '$bad' must be a target name, with letters, digits and ._/- only"
done
run 0 key INPUTS_NAME=native INPUTS_KEY_PATHS="" INPUTS_MAKE="sub/dir-target.1 _x" FILES_HASH=h
ok "key: a make word that starts with a dash or holds a shell character is refused; a path-like target is allowed"

run 0 key INPUTS_NAME=native INPUTS_KEY_PATHS="vendor/engine vendor/tool" INPUTS_MAKE="build-a" FILES_HASH=abc123
same "$dir/result" "key=native-Linux-X64-$engine_rev-$tool_rev-abc123-$recipe"
ok "key: key paths separated by spaces give the same key as one per line"

run 0 lists INPUTS_PATHS="out/a.bin  out/*.wasm
out/b.json" INPUTS_KEY_FILES=" build.json	tool/versions.env"
same "$dir/result" "paths<<__RESULT_paths__
out/a.bin
out/*.wasm
out/b.json
__RESULT_paths__
key-files<<__RESULT_key-files__
build.json
tool/versions.env
__RESULT_key-files__"
ok "lists: paths and key files separated by any whitespace come out one per line, a pattern unexpanded"

for bad in /abs vendor/../x 'vendor/a$b'; do
  run 1 key INPUTS_NAME=native INPUTS_KEY_PATHS="$bad" INPUTS_MAKE="build-a" FILES_HASH=h
  has "$dir/out" "::error::artifact-cache: key path '$bad' must be relative, with letters, digits and ._/- only"
done
run 1 key INPUTS_NAME=native INPUTS_KEY_PATHS="vendor/missing" INPUTS_MAKE="build-a" FILES_HASH=h
has "$dir/out" "::error::artifact-cache: git has no revision for key path 'vendor/missing'"
[ ! -s "$dir/result" ] || fail "a key was written although the key path failed"
ok "key: an absolute path, a climbing path, odd characters and a path git cannot resolve are refused, and no key is written"

# --- build ---------------------------------------------------------------

mkdir -p "$dir/work/out"
: > "$dir/work/out/a.bin"; : > "$dir/work/out/b.bin"
buildrun() { # buildrun <expected exit> <ready files> <make words> [VAR=value...]
  local want="$1" ready="$2" words="$3" got=0
  shift 3
  : > "$dir/order"; : > "$dir/out"; rm -f "$dir/result" "$dir/work/out/missing.bin"
  (
    cd "$dir/work"
    env ORDER_LOG="$dir/order" RESULT_FILE="$dir/result" PATH="$dir/bin:$PATH" INPUTS_READY_FILES="$ready" INPUTS_MAKE="$words" "$@" \
      "$bash_bin" "$here/artifact_cache.sh" build
  ) > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "build: exit $got, expected $want"; fi
}

buildrun 0 "out/a.bin
out/b.bin" "build-a build-b"
same "$dir/out" "artifact-cache artifact present: skipping the build"
[ ! -s "$dir/order" ] || fail "make ran although every ready file exists"
ok "build: every ready file present skips the build"

buildrun 0 "out/a.bin
out/b.bin" "build-a build-b" INPUTS_CACHE_HIT=true
same "$dir/result" "cache-hit=true"
buildrun 0 "out/a.bin
out/missing.bin" "build-a" INPUTS_CACHE_HIT=false
same "$dir/result" "cache-hit=false"
buildrun 0 "out/a.bin
out/b.bin" "build-a build-b"
[ ! -s "$dir/result" ] || fail "no cache answer: a result was written: $(cat "$dir/result")"
ok "build: the cache's answer is a result before anything builds, and there is none when no cache answered"

buildrun 0 "out/a.bin
out/missing.bin
out/b.bin" "build-a  build-b/c"
same "$dir/order" "make
  word: build-a
  word: build-b/c"
[ -z "$(cat "$dir/out")" ] || { cat "$dir/out" >&2; fail "unexpected output of a build"; }
ok "build: one ready file missing runs make once with every word, in order"

buildrun 0 "out/a.bin out/missing.bin" "build-a
build-b/c"
same "$dir/order" "make
  word: build-a
  word: build-b/c"
ok "build: ready files and make words separated by any whitespace are all read"

buildrun 0 "" "build-a"
same "$dir/out" "artifact-cache artifact present: skipping the build"
buildrun 0 "out/a.bin

out/b.bin" "build-a"
same "$dir/out" "artifact-cache artifact present: skipping the build"
ok "build: an empty ready list, or blank lines in it, skip the build"

buildrun 1 "out/a.bin out/missing.bin" "build-a" MAKE_LEAVES_OUT=1
has "$dir/out" "::error::artifact-cache: make build-a ended and out/missing.bin does not exist"
ok "build: a make that does not write a ready file is refused, so no archive without it is saved"

buildrun 3 "out/missing.bin" "build-a" MAKE_FAIL=1
ok "build: a make that fails fails the step with its status"

# --- the steps of action.yml ---

steps="$(yq -r '.runs.steps[] | (.name // "-") + "|" + (.uses // "-" | sub("@.*"; ""))' "$here/action.yml")"
[ "$(grep -n 'Build when not restored' <<< "$steps" | cut -d: -f1)" = "$(($(wc -l <<< "$steps") - 1))" ] \
  || fail "the build is not the step before the last: $steps"
[ "$(tail -n 1 <<< "$steps")" = "Save what was built|whuppi/ci/actions/capabilities/registry-cache" ] || fail "the last step does not save: $steps"
[ "$(yq -r '[.runs.steps[] | select(.name == "Restore") | .with | has("fallback")] | .[0]' "$here/action.yml")" = false ] \
  || fail "the restore names a fallback: a finished artifact is used on its exact key only"
ok "the artifact is saved in the step right after its build, before the row's own target"

# --- usage ---------------------------------------------------------------

run 2 no-such-phase
has "$dir/out" "usage: artifact_cache.sh"
ok "an unknown phase prints the usage and exits 2"
echo "artifact_cache_test: all cases pass"
