#!/usr/bin/env bash
# Proves fvm.sh offline, for each phase and system. Nothing is downloaded
# and nothing is installed outside a temporary folder: a stub stands in for the
# download script (it serves archives the test builds), for the command that
# runs as root, for uname and for fvm itself, and fvm.sh's two fixed
# folders move inside the temporary folder through its FVM_ROOT override. Covers:
#   version  the Flutter version of .fvmrc, pinned against the expression the
#            action ran inside its YAML, the error for a file that names none,
#            and the result line appended to a file that already has lines
#   tool     per system (Linux, macOS arm64 and x64, Windows): the address,
#            the pinned hash, the unpack, the whole tool copied to its fixed
#            folder, the pub cache folder on Windows; an unsupported system or
#            architecture and a failed download stop the script
#   sdk      per system: the tool's folder first on PATH, the cache variables,
#            and the fvm commands in their order, with the answers on stdin
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
# shellcheck source=/dev/null
source "$root/tool/versions.env"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/serve" "$dir/work"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs and the files they serve ---------------------------------

# The archive holds an fvm/ subdir: the launcher plus its bundled src/ runtime.
mkdir -p "$dir/build/fvm/src"
cat > "$dir/build/fvm/fvm" <<'STUB'
#!/usr/bin/env bash
echo "fvm $*" >> "$ORDER_LOG"
echo "env FVM_CACHE_PATH=${FVM_CACHE_PATH-unset} PUB_CACHE=${PUB_CACHE-unset}" >> "$ORDER_LOG"
if [ "$1" = install ]; then cat >> "$ORDER_LOG.stdin"; fi
if [ -n "${FVM_FAIL:-}" ] && [ "$*" = "$FVM_FAIL" ]; then exit 1; fi
exit 0
STUB
echo "runtime" > "$dir/build/fvm/src/runtime.txt"
chmod +x "$dir/build/fvm/fvm"
tar -czf "$dir/serve/fvm.tar.gz" -C "$dir/build" fvm
(cd "$dir/build" && zip -qr "$dir/serve/fvm.zip" fvm)

# fetch.sh <url> <sha> <dest>: logs the call and copies the archive the URL
# names; FETCH_FAIL makes the download fail.
cat > "$dir/fetch.sh" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$ORDER_LOG"
if [ -n "${FETCH_FAIL:-}" ]; then echo "download failed: $1" >&2; exit 1; fi
case "$1" in
  *.zip) cp "$SERVE/fvm.zip" "$3" ;;
  *.tar.gz) cp "$SERVE/fvm.tar.gz" "$3" ;;
  *) echo "stub fetch: unknown $1" >&2; exit 1 ;;
esac
STUB
cat > "$dir/asroot.sh" <<'STUB'
#!/usr/bin/env bash
echo "root $*" >> "$ORDER_LOG"
exec "$@"
STUB
# uname -s and uname -m answer from UNAME_S and UNAME_M.
cat > "$dir/bin/uname" <<'STUB'
#!/usr/bin/env bash
case "$1" in -s) echo "$UNAME_S" ;; -m) echo "$UNAME_M" ;; esac
STUB
chmod +x "$dir/fetch.sh" "$dir/asroot.sh" "$dir/bin/uname"

# --- running the script --------------------------------------------------

# run <expected exit> <phase> <uname -s> <uname -m> [VAR=value...]: runs
# fvm.sh in a work folder of its own; output in $dir/out, the order log in
# $dir/order, the answers fvm was given in $dir/order.stdin. The system's
# folders are under $s (set by the caller).
run() {
  local want="$1" phase="$2" us="$3" um="$4" got=0
  shift 4
  : > "$dir/order"; : > "$dir/order.stdin"; : > "$dir/out"
  (cd "$dir/work" && env UNAME_S="$us" UNAME_M="$um" ORDER_LOG="$dir/order" SERVE="$dir/serve" \
    FVM_FETCH="$dir/fetch.sh" FVM_ROOT="$s" FVM_AS_ROOT= HOME="$s/home" \
    RUNNER_TEMP="$s/runner-temp" RUNNER_TOOL_CACHE="$s/toolcache" PATH="$dir/bin:$PATH" "$@" \
    bash "$here/fvm.sh" "$phase" > "$dir/out" 2>&1) || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$phase $us $um: exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
fresh() { s="$dir/$1"; rm -rf "$s"; mkdir -p "$s/runner-temp" "$s/home"; }
base="https://github.com/leoafarias/fvm/releases/download/$FVM_VERSION"

# --- version -------------------------------------------------------------

fresh version
printf '{\n  "flutter": "3.41.2",\n  "flavors": {}\n}\n' > "$dir/work/.fvmrc"
# The expression the action ran in its YAML before the script held it.
old=$(cd "$dir/work" && jq -r '.flutter // empty' .fvmrc)
printf 'earlier=1\n' > "$dir/result"
run 0 version Linux x86_64 RESULT_FILE="$dir/result"
[ "$(sed -n 2p "$dir/result")" = "version=$old" ] || { cat "$dir/result" >&2; fail "version: not the old expression's result"; }
[ "$(sed -n 1p "$dir/result")" = "earlier=1" ] || fail "version: the lines already in the result file were overwritten"
[ "$old" = 3.41.2 ] || fail "version: the sample file gave $old"
ok "version: the line is version=<the version of .fvmrc>, the same as the old expression, appended to the result file"
printf '{"flutter": ""}' > "$dir/work/.fvmrc"
run 1 version Linux x86_64 RESULT_FILE="$dir/result"
has "$dir/out" "::error::fvm: .fvmrc names no flutter version"
printf '{"channel": "stable"}' > "$dir/work/.fvmrc"
run 1 version Linux x86_64 RESULT_FILE="$dir/result"
has "$dir/out" "::error::fvm: .fvmrc names no flutter version"
ok "version: a file that names no Flutter version exits 1 with the error"
rm "$dir/work/.fvmrc"

# --- tool ----------------------------------------------------------------

# check_tool <name> <folder under $s>: the whole tool is in the folder.
check_tool() {
  [ -x "$s/$2/fvm" ] || fail "$1: the launcher is not in $2 or not executable"
  [ -f "$s/$2/src/runtime.txt" ] || fail "$1: the bundled runtime was not copied to $2"
}

fresh linux
run 0 tool Linux x86_64 FVM_AS_ROOT="$dir/asroot.sh"
has "$dir/out" "Platform: linux-x64 — fvm $FVM_VERSION"
has "$dir/order" "fetch $base/fvm-$FVM_VERSION-linux-x64.tar.gz $FVM_SHA256_LINUX_X64"
check_tool Linux opt/fvm
[ -x "$s/toolcache/fvm/fvm/fvm" ] || fail "Linux: the tool was not unpacked into the tool cache"
[ ! -e "$s/runner-temp/fvm.tar.gz" ] || fail "Linux: the download was left behind"
has "$dir/order" "root mkdir -p $s/opt/fvm"
has "$dir/order" "root cp -R $s/toolcache/fvm/fvm/. $s/opt/fvm/"
[ ! -e "$s/runner-temp/pub-cache" ] || fail "Linux: a pub cache folder was made"
ok "Linux: address and hash, unpacked, the whole tool copied to /opt/fvm through the root command"

fresh macos-arm
run 0 tool Darwin arm64
has "$dir/out" "Platform: macos-arm64 — fvm $FVM_VERSION"
has "$dir/order" "fetch $base/fvm-$FVM_VERSION-macos-arm64.tar.gz $FVM_SHA256_MACOS_ARM64"
check_tool macOS opt/fvm
fresh macos-x64
run 0 tool Darwin x86_64
has "$dir/order" "fetch $base/fvm-$FVM_VERSION-macos-x64.tar.gz $FVM_SHA256_MACOS_X64"
ok "macOS: the arm64 and the x64 build, each with its own hash"

fresh linux-aarch64
run 0 tool Linux aarch64
has "$dir/out" "Platform: linux-arm64 — fvm $FVM_VERSION"
has "$dir/order" "fetch $base/fvm-$FVM_VERSION-linux-arm64.tar.gz "
ok "an aarch64 machine is named arm64, and a missing pin goes to the download script as an empty hash"

fresh windows
run 0 tool MINGW64_NT-10.0 x86_64 FVM_AS_ROOT="$dir/asroot.sh"
has "$dir/out" "Platform: windows-x64 — fvm $FVM_VERSION"
has "$dir/order" "fetch $base/fvm-$FVM_VERSION-windows-x64.zip $FVM_SHA256_WINDOWS_X64"
check_tool Windows c/fvm
[ -d "$s/runner-temp/pub-cache" ] || fail "Windows: no pub cache folder on the workspace drive"
[ ! -e "$s/runner-temp/fvm.zip" ] || fail "Windows: the download was left behind"
hasnt "$dir/order" "root "
ok "Windows: the zip, the whole tool copied to /c/fvm with no root command, the pub cache folder made"

fresh other-os
run 1 tool Plan9 x86_64
has "$dir/out" "::error::fvm: Unsupported OS: Plan9"
run 1 tool Linux riscv64
has "$dir/out" "::error::fvm: Unsupported arch: riscv64"
[ ! -s "$dir/order" ] || fail "an unsupported system fetched something"
ok "an unsupported system or architecture exits 1 before anything is fetched"

fresh down
run 1 tool Linux x86_64 FETCH_FAIL=1
[ ! -e "$s/opt" ] || fail "something was installed after a failed download"
ok "a failed download stops the script before anything is installed"

# --- sdk -----------------------------------------------------------------

fresh sdk-linux
# The stub fvm is found only through the tool's folder on PATH.
mkdir -p "$s/opt"; cp -R "$dir/build/fvm" "$s/opt/fvm"
run 0 sdk Linux x86_64
grep -v '^env ' "$dir/order" > "$dir/cmds"
cat > "$dir/want" <<'WANT'
fvm --version
fvm install
fvm flutter config --no-analytics
fvm dart --version
fvm flutter --version
fvm flutter pub get
WANT
diff "$dir/want" "$dir/cmds" >/dev/null || { cat "$dir/cmds" >&2; fail "Linux: the fvm commands, or their order"; }
printf 'yes\nyes\n' | diff - "$dir/order.stdin" >/dev/null || fail "Linux: fvm install was not answered yes twice"
has "$dir/order" "env FVM_CACHE_PATH=$s/home/.fvm_cache PUB_CACHE=unset"
has "$dir/out" "::group::SDK versions"
has "$dir/out" "::endgroup::"
has "$dir/out" "::group::flutter pub get"
ok "Linux: the commands in their order, two yes answers, FVM_CACHE_PATH set, PUB_CACHE left alone"

fresh sdk-windows
mkdir -p "$s/c"; cp -R "$dir/build/fvm" "$s/c/fvm"
run 0 sdk MINGW64_NT-10.0 x86_64
has "$dir/order" "env FVM_CACHE_PATH=$s/home/.fvm_cache PUB_CACHE=$s/runner-temp/pub-cache"
ok "Windows: fvm is found in /c/fvm, and PUB_CACHE is the workspace drive's folder"

# A config failure never stops the script; any other failing command does.
run 0 sdk MINGW64_NT-10.0 x86_64 FVM_FAIL="flutter config --no-analytics"
has "$dir/order" "fvm flutter pub get"
ok "sdk: a failing analytics switch does not stop the script"
run 1 sdk MINGW64_NT-10.0 x86_64 FVM_FAIL="flutter pub get"
run 1 sdk MINGW64_NT-10.0 x86_64 FVM_FAIL="install"
hasnt "$dir/order" "fvm dart --version"
ok "sdk: a failing fvm install or pub get exits 1, and stops what follows"

run 2 bogus Linux x86_64
ok "a phase that does not exist exits 2"
echo "fvm_test: all cases pass"
