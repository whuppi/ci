#!/usr/bin/env bash
# Tests: build_translator.sh push_translator.sh install_translator.sh check_translator.sh fetch_back_translator.sh
# Proves the road of the translator library offline: stubs stand for git, cmake, ninja,
# strip, the package installers and oras, whose "registry" is a folder. One folder is built,
# pushed and installed over the release's library, and the check reads a folder in the place
# of /proc. Cases: the whole road; no digest pinned; a changed manifest, archive or version,
# a release with no library, a process with another library and no process at all are
# refused; and a copy of the installer that does not compare the versions, which these cases
# catch. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT
mkdir -p "$dir/bin" "$dir/registry"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

source_commit=1111111111111111111111111111111111111111
translator_commit=2222222222222222222222222222222222222222
pins() {  # pins <translator reference> [version]
  printf 'X86SIM_VERSION="%s"\nX86SIM_SOURCE_COMMIT="%s"\nX86SIM_TRANSLATOR_COMMIT="%s"\nX86SIM_TRANSLATOR="%s"\n' \
    "${2:-0.24.0}" "$source_commit" "$translator_commit" "$1" > "$dir/pins"
}
pins ""

# git: init makes the folder, fetch remembers the commit, checkout lays out the sources.
cat > "$dir/bin/git" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = init ]; then mkdir -p "$3"; exit 0; fi
folder="$2"; shift 2
case "$1" in
  fetch) echo "${!#}" > "$folder/.commit" ;;
  checkout)
    mkdir -p "$folder"
    case "$folder" in
      */external/dynarmic)
        for x in fmt mcl robin-map xbyak zycore zydis; do mkdir -p "$folder/externals/$x"; echo "$x" > "$folder/externals/$x/LICENSE"; done
        echo 0BSD > "$folder/LICENSE.txt" ;;
      *)
        mkdir -p "$folder/build/release" "$folder/linux/arm64jit/third_party/astcenc" "$folder/external/dynarmic"
        echo GPL > "$folder/LICENSE"; echo notice > "$folder/NOTICE"
        echo apache > "$folder/linux/arm64jit/third_party/astcenc/LICENSE.txt"
        printf '#!/bin/sh\necho deps >> "$CALLS"\n' > "$folder/build/release/deps-ubuntu.sh" ;;
    esac ;;
  rev-parse) cat "$folder/.commit" ;;
  submodule) echo submodules >> "$CALLS" ;;
esac
STUB
cat > "$dir/bin/cmake" <<'STUB'
#!/usr/bin/env bash
[ "$1" = --build ] || exit 0
mkdir -p "$2/tests"
printf '#!/bin/sh\necho tests >> "$CALLS"\n[ -z "${TESTS_FAIL:-}" ]\n' > "$2/tests/dynarmic_tests"
chmod +x "$2/tests/dynarmic_tests"
STUB
cat > "$dir/bin/ninja" <<'STUB'
#!/usr/bin/env bash
mkdir -p "$2"; echo "our library" > "$2/libarm64jit.so"
STUB
printf '#!/bin/sh\n:\n' > "$dir/bin/strip"
printf '#!/bin/sh\n:\n' > "$dir/bin/apt-get"
printf '#!/bin/sh\nexec "$@"\n' > "$dir/bin/sudo"
# oras: the registry is a folder of manifests and blobs by digest
cat > "$dir/bin/oras" <<'STUB'
#!/usr/bin/env bash
sha() { openssl dgst -sha256 -r "$1" | cut -d' ' -f1; }
case "$1 $2" in
  "push "*)
    while [ "$1" != --export-manifest ]; do shift; done
    manifest="$2" archive="${4%%:*}"
    cp "$archive" "$REGISTRY/$(sha "$archive")"
    printf '{"artifactType":"application/vnd.whuppi.x86sim-translator.v1","layers":[{"digest":"sha256:%s"}]}' "$(sha "$archive")" > "$manifest"
    cp "$manifest" "$REGISTRY/$(sha "$manifest")" ;;
  "manifest fetch" | "blob fetch") out="$4" ref="${!#}"; cp "$REGISTRY/${ref##*sha256:}" "$out" ;;
esac
STUB
chmod +x "$dir/bin/"*

# run <expected exit> <script> [argument...]; VAR=value before run sets the environment
run() {
  local want="$1" script="$2" status=0
  shift 2
  env PATH="$dir/bin:$PATH" CALLS="$dir/calls" REGISTRY="$dir/registry" X86SIM_PINS="$dir/pins" X86SIM_ORAS="$dir/bin/oras" \
    X86SIM_TMP="$dir/state" X86SIM_AS_ROOT= X86SIM_PROC="$dir/proc" RUNNER_TEMP="$dir" RESULT_FILE="$dir/result" \
    bash "$script" "$@" > "$dir/out" 2>&1 || status=$?
  [ "$status" = "$want" ] || { cat "$dir/out" >&2; fail "exit $status, expected $want for $script $*"; }
}

: > "$dir/calls"; : > "$dir/result"
run 0 "$here/build_translator.sh" "$dir/work" "$dir/built"
has "$dir/calls" deps
has "$dir/calls" tests
has "$dir/built/SOURCES.txt" "https://github.com/whuppi/x86sim at $source_commit"
has "$dir/built/SOURCES.txt" "https://github.com/whuppi/dynarmic at $translator_commit"
[ "$(cat "$dir/built/x86sim-version")" = 0.24.0 ] || fail "the folder does not say which x86Sim it is for"
for file in x86sim-LICENSE x86sim-NOTICE dynarmic-LICENSE fmt-LICENSE zydis-LICENSE astcenc-LICENSE.txt; do
  [ -f "$dir/built/licenses/$file" ] || fail "no licence $file"
done
ok "the sources at the pinned commits are tested, built and laid out with their licences"
TESTS_FAIL=1 run 1 "$here/build_translator.sh" "$dir/work2" "$dir/built2"
has "$dir/out" "the translator's tests failed"
[ ! -f "$dir/built2/libarm64jit.so" ] || fail "a library was laid out after failed tests"
X86SIM_TESTS_LIMIT=60 run 0 "$here/build_translator.sh" "$dir/work3" "$dir/built3"
ok "failed tests give no library"

run 0 "$here/push_translator.sh" "$dir/built" ghcr.io/whuppi/ci/x86sim-translator:run-1
digest="$(sed -n 's/^digest=//p' "$dir/result")"
[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || fail "no digest came out of the push: $(cat "$dir/out")"
ref="ghcr.io/whuppi/ci/x86sim-translator@$digest"

release() { rm -rf "$dir/state"; mkdir -p "$dir/state/x86sim/appimage/usr/lib"; echo theirs > "$dir/state/x86sim/appimage/usr/lib/libarm64jit.so"; }
# the copy x86Sim runs, as a restored state folder brings it
copied() { mkdir -p "$dir/state/x86sim/data/app/0.24.0/darling/libexec"; echo theirs > "$dir/state/x86sim/data/app/0.24.0/darling/libexec/libarm64jit.so"; }
release
pins ""
run 0 "$here/install_translator.sh"
has "$dir/out" "no translator is pinned"
[ "$(cat "$dir/state/x86sim/appimage/usr/lib/libarm64jit.so")" = theirs ] || fail "a library was changed with no pin"
run 0 "$here/check_translator.sh"
ok "with no digest pinned, x86Sim's own library stays and nothing is checked"

pins "$ref"
X86SIM_TRANSLATOR_LIMIT=60 run 0 "$here/install_translator.sh"
[ "$(cat "$dir/state/x86sim/appimage/usr/lib/libarm64jit.so")" = "our library" ] || fail "the release's library was not replaced"
[ -f "$dir/state/x86sim/translator.sha256" ] || fail "no checksum for the check"
has "$dir/out" "it replaces $(printf 'theirs\n' | openssl dgst -sha256 -r | cut -c1-16)"
ok "the pinned archive is fetched by its digest and put over the release's library"

# mapped <pid> <library text>: a process that has that library mapped
mapped() {
  mkdir -p "$dir/proc/$1/map_files"
  echo "7f00-7f10 r-xp 00000000 00:00 1 /x/libarm64jit.so" > "$dir/proc/$1/maps"
  echo "$2" > "$dir/proc/$1/map_files/7f00-7f10"
}
rm -rf "$dir/proc"; mkdir -p "$dir/proc"
run 1 "$here/check_translator.sh"
has "$dir/out" "no process has the translator mapped"
mapped 10 "our library"
mapped 11 "our library"
run 0 "$here/check_translator.sh"
has "$dir/out" "2 processes run the pinned translator"
mapped 12 theirs
run 1 "$here/check_translator.sh"
has "$dir/out" "process 12 has another translator mapped"
has "$dir/out" "from /x/libarm64jit.so"
has "$dir/out" "1 of 3 processes have another translator mapped"
ok "every process must have the pinned library, and one at least"

pins ""
run 0 "$here/fetch_back_translator.sh" "$dir/built" "$ref"
has "$dir/out" "X86SIM_TRANSLATOR=\"$ref\""
echo other > "$dir/built3/libarm64jit.so"
run 1 "$here/fetch_back_translator.sh" "$dir/built3" "$ref"
has "$dir/out" "the fetched library is not the built one"
ok "the fetch back prints the pin only for the library that was built"

release; copied; pins "$ref"
run 1 "$here/install_translator.sh"
has "$dir/out" "a copy of the translator already stands at $dir/state/x86sim/data/app/0.24.0/darling/libexec/libarm64jit.so"
[ "$(cat "$dir/state/x86sim/appimage/usr/lib/libarm64jit.so")" = theirs ] || fail "the release was changed beside a copy"
pins ""
run 0 "$here/install_translator.sh"
ok "a copy that already stands is refused before anything is changed, and left alone with no pin"

release; pins "$ref" 0.25.0
run 1 "$here/install_translator.sh"
has "$dir/out" "built for x86Sim 0.24.0, and 0.25.0 is pinned"
# A copy that does not compare the versions, in a tree of links so that it finds what the real
# one finds: it takes the library of another version, which the case above refuses.
mkdir -p "$dir/mirror/actions/capabilities/x86sim"
ln -s "$here/../macos-vm" "$here/../registry-cache" "$dir/mirror/actions/capabilities/"
ln -s "$here/../../../tool" "$dir/mirror/tool"
ln -s "$here/x86sim_limits.sh" "$dir/mirror/actions/capabilities/x86sim/"
sed 's/\[ "$built_for" = "${X86SIM_VERSION:-}" \] ||/true ||/' "$here/install_translator.sh" > "$dir/mirror/actions/capabilities/x86sim/install_translator.sh"
grep -F 'true ||' "$dir/mirror/actions/capabilities/x86sim/install_translator.sh" > /dev/null || fail "the broken copy was not made"
release
run 0 "$dir/mirror/actions/capabilities/x86sim/install_translator.sh"
[ "$(cat "$dir/state/x86sim/appimage/usr/lib/libarm64jit.so")" = "our library" ] || fail "the broken copy did not take the library"
ok "a library of another version is refused, and a copy that does not compare takes it"
# And one that does not look for a copy takes a state folder that has one.
sed 's/\[ -z "$stands" \] ||/true ||/' "$here/install_translator.sh" > "$dir/mirror/actions/capabilities/x86sim/install_translator.sh"
grep -F 'true ||' "$dir/mirror/actions/capabilities/x86sim/install_translator.sh" > /dev/null || fail "the broken copy was not made"
release; copied; pins "$ref"
run 0 "$dir/mirror/actions/capabilities/x86sim/install_translator.sh"
ok "a copy that does not look takes a state folder with a copy in it"

release; pins "ghcr.io/whuppi/ci/x86sim-translator@sha256:$(printf '0%.0s' {1..64})"
run 1 "$here/install_translator.sh"
has "$dir/out" "could not be fetched"
echo tampered >> "$dir/registry/${digest#sha256:}"
release; pins "$ref"
run 1 "$here/install_translator.sh"
has "$dir/out" "does not have the digest"
release; rm "$dir/state/x86sim/appimage/usr/lib/libarm64jit.so"
rm "$dir/registry/"*; : > "$dir/result"
run 0 "$here/push_translator.sh" "$dir/built" ghcr.io/whuppi/ci/x86sim-translator:run-2
pins "ghcr.io/whuppi/ci/x86sim-translator@$(sed -n 's/^digest=//p' "$dir/result")"
run 1 "$here/install_translator.sh"
has "$dir/out" "holds no libarm64jit.so to replace"
pins "ghcr.io/whuppi/ci/x86sim-translator:latest"
run 1 "$here/install_translator.sh"
has "$dir/out" "@sha256:<64 hex digits>"
ok "a missing or changed archive, a release with no library and a tag are refused"
echo "translator_test: all cases pass"
