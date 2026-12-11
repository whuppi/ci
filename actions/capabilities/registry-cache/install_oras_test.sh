#!/usr/bin/env bash
# Proves install_oras.sh offline, for each system. Nothing is downloaded and nothing
# is installed outside a temporary folder: a stub stands in for the download
# script (it serves archives the test builds), for the zip unpacker, for uname
# and for oras, and install_oras.sh's folders point inside the temporary folder
# through its own overrides. Covers:
#   Linux    the x64 URL and hash, the archive unpacked into the install
#            folder, the marker, the result file
#   macOS    the arm64 URL and hash under Go's words (darwin, arm64)
#   Windows  the zip URL and hash, the unpacker called with its member
#   all      a pinned oras already in place downloads nothing; an unsupported
#            system or architecture exits 1; a failed download leaves no
#            marker and no result; an architecture with no pinned hash passes
#            the fetch script an empty hash, which refuses it
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
# shellcheck source=/dev/null
source "$root/tool/versions.env"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/serve" "$dir/build"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs and the files they serve ---------------------------------

printf '#!/usr/bin/env bash\necho "Version: %s"\necho "Go version: go1.x"\n' "$ORAS_VERSION" > "$dir/build/oras"
chmod +x "$dir/build/oras"
tar -czf "$dir/serve/oras.tar.gz" -C "$dir/build" oras
: > "$dir/serve/oras.zip"

# fetch.sh <url> <sha> <dest>: logs the call and copies the file the URL names;
# FETCH_FAIL, when it matches the URL, makes the download fail.
cat > "$dir/fetch.sh" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$ORDER_LOG"
if [ -n "${FETCH_FAIL:-}" ] && [[ "$1" == *"$FETCH_FAIL"* ]]; then echo "download failed: $1" >&2; exit 1; fi
case "$1" in
  *.tar.gz) cp "$SERVE/oras.tar.gz" "$3" ;;
  *.zip) cp "$SERVE/oras.zip" "$3" ;;
  *) echo "stub fetch: unknown $1" >&2; exit 1 ;;
esac
STUB
# unpack.sh <zip> <dest> <member>: logs the call.
cat > "$dir/unpack.sh" <<'STUB'
#!/usr/bin/env bash
echo "unpack $1 $2 $3" >> "$ORDER_LOG"
mkdir -p "$2"
STUB
# asroot.sh <command...>: logs, then runs the command as the caller.
cat > "$dir/asroot.sh" <<'STUB'
#!/usr/bin/env bash
echo "root $*" >> "$ORDER_LOG"
exec "$@"
STUB
# uname -s / -m answer from UNAME_S and UNAME_M.
cat > "$dir/bin/uname" <<'STUB'
#!/usr/bin/env bash
case "$1" in -s) echo "$UNAME_S" ;; -m) echo "$UNAME_M" ;; *) exit 1 ;; esac
STUB
cp "$dir/build/oras" "$dir/bin/oras"
chmod +x "$dir/fetch.sh" "$dir/unpack.sh" "$dir/asroot.sh" "$dir/bin/uname"

# --- running the script --------------------------------------------------

# run <expected exit> <uname -s> <uname -m> [VAR=value...]: runs install_oras.sh in a
# folder of its own ($s, set by the caller); output in $dir/out, the order log
# in $dir/order, the result file in $dir/result. The oras stub is always on
# PATH, so only the marker file decides whether a run skips the install.
run() {
  local want="$1" us="$2" um="$3" got=0 p="$dir/bin:$PATH"
  shift 3
  : > "$dir/order"; : > "$dir/out"; rm -f "$dir/result"
  env UNAME_S="$us" UNAME_M="$um" RESULT_FILE="$dir/result" ORDER_LOG="$dir/order" SERVE="$dir/serve" \
    REGISTRY_CACHE_FETCH="$dir/fetch.sh" REGISTRY_CACHE_UNPACK_ZIP="$dir/unpack.sh" REGISTRY_CACHE_AS_ROOT= \
    REGISTRY_CACHE_OPT_DIR="$s/opt-oras" REGISTRY_CACHE_WIN_DIR="$s/win-oras" REGISTRY_CACHE_MARKER="$s/marker" \
    RUNNER_TEMP="$s/runner-temp" PATH="$p" "$@" \
    bash "$here/install_oras.sh" > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$us/$um: exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

base="https://github.com/oras-project/oras/releases/download/v$ORAS_VERSION"

# --- Linux ---------------------------------------------------------------

s="$dir/linux"; mkdir -p "$s/runner-temp"
run 0 Linux x86_64
has "$dir/order" "fetch $base/oras_${ORAS_VERSION}_linux_amd64.tar.gz $ORAS_SHA256_LINUX_X64"
ok "Linux x64: the URL and the pinned hash are the ones in versions.env"
[ -x "$s/opt-oras/oras" ] || fail "Linux: oras not unpacked into the install folder"
[ ! -e "$s/runner-temp/oras.tar.gz" ] || fail "Linux: the download was left behind"
[ -f "$s/marker" ] || fail "Linux: no marker after the install"
ok "Linux: oras is unpacked, the download is removed, the marker is written"
has "$dir/out" "oras $ORAS_VERSION (linux-x64, pinned, verified)"
has "$dir/out" "Version: $ORAS_VERSION"
hasnt "$dir/out" "Go version"
has "$dir/result" "installed=true"
ok "Linux: the printed lines are the ones the action printed, and the result says installed"

# --- macOS ---------------------------------------------------------------

s="$dir/mac"; mkdir -p "$s/runner-temp"
run 0 Darwin arm64
has "$dir/order" "fetch $base/oras_${ORAS_VERSION}_darwin_arm64.tar.gz $ORAS_SHA256_MACOS_ARM64"
has "$dir/out" "oras $ORAS_VERSION (macos-arm64, pinned, verified)"
[ -x "$s/opt-oras/oras" ] || fail "macOS: oras not unpacked"
ok "macOS arm64: Go's words in the URL, the macOS arm64 hash, the unpacked program"
s="$dir/mac-x64"; mkdir -p "$s/runner-temp"
run 0 Darwin x86_64
has "$dir/order" "fetch $base/oras_${ORAS_VERSION}_darwin_amd64.tar.gz $ORAS_SHA256_MACOS_X64"
ok "macOS x64: the amd64 URL and the macOS x64 hash"

# --- Windows -------------------------------------------------------------

s="$dir/win"; mkdir -p "$s/runner-temp"
run 0 MINGW64_NT-10.0 x86_64
has "$dir/order" "fetch $base/oras_${ORAS_VERSION}_windows_amd64.zip $ORAS_SHA256_WINDOWS_X64"
has "$dir/order" "unpack $s/runner-temp/oras.zip $s/win-oras oras.exe"
[ ! -e "$s/runner-temp/oras.zip" ] || fail "Windows: the download was left behind"
has "$dir/result" "installed=true"
has "$dir/out" "oras $ORAS_VERSION (windows-x64, pinned, verified)"
ok "Windows: the zip URL and hash, the unpacker called with its member, the download removed"

# --- every system --------------------------------------------------------

s="$dir/have"; mkdir -p "$s/runner-temp"; : > "$s/marker"
run 0 Linux x86_64
[ ! -s "$dir/order" ] || fail "a pinned oras in place was fetched again"
has "$dir/result" "installed=false"
[ ! -e "$s/opt-oras" ] || fail "a pinned oras in place was unpacked again"
ok "oras and the marker in place: nothing is downloaded, and the result says not installed"

s="$dir/other"; mkdir -p "$s/runner-temp"
run 1 Plan9 x86_64
has "$dir/out" "::error::registry-cache: Unsupported OS: Plan9"
run 1 Linux riscv64
has "$dir/out" "::error::registry-cache: Unsupported arch: riscv64"
[ ! -s "$dir/order" ] || fail "an unsupported system fetched something"
ok "an unsupported system or architecture exits 1 before anything is fetched"

run 0 Linux aarch64
has "$dir/order" "fetch $base/oras_${ORAS_VERSION}_linux_arm64.tar.gz "
hasnt "$dir/order" "fetch $base/oras_${ORAS_VERSION}_linux_arm64.tar.gz $ORAS_SHA256_LINUX_X64"
ok "an architecture without a pinned hash passes the fetch script an empty hash"

s="$dir/down"; mkdir -p "$s/runner-temp"
run 1 Linux x86_64 FETCH_FAIL=oras_
[ ! -e "$s/opt-oras" ] || fail "something was installed after a failed download"
[ ! -e "$s/marker" ] || fail "a marker after a failed download"
[ ! -f "$dir/result" ] || fail "a result file after a failed download"
ok "a failed download stops the script before anything is installed or marked"

s="$dir/as-root"; mkdir -p "$s/runner-temp"
run 0 Linux x86_64 REGISTRY_CACHE_AS_ROOT="$dir/asroot.sh"
has "$dir/order" "root mkdir -p $s/opt-oras"
has "$dir/order" "root tar xzf $s/runner-temp/oras.tar.gz -C $s/opt-oras oras"
ok "Linux: the writes go through the root command"
echo "install_oras_test: all cases pass"
