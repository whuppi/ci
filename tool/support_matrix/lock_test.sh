#!/usr/bin/env bash
# Proves lock.sh offline. A fake whuppi/ci tree in a temporary folder holds lock.sh,
# support.sh, pins.sh and fetch_verified.sh; a fake package holds only its own
# versions.env, so the helpers must come from the tree beside the script. A stub
# stands in for the download script (it serves a platforms file and a tarball the
# test built) and another for the Dart tool (it records its arguments and the
# files it was given).
# Nothing is downloaded. Covers:
#   the tool gets the platforms file, the ref and, with MDN_BCD_VERSION, the data file
#   without MDN_BCD_VERSION no tarball is fetched and no --bcd is passed
#   the downloads are asked for by the pinned URL and hash
#   further arguments are passed on
#   a malformed ref exits 2 before any fetch, naming the key
#   without FLUTTER_PLATFORMS_REF no Flutter file is fetched and no --flutter is passed
#   a failed fetch stops before the tool runs
#   the tool's exit code is the script's
#   the download folder is gone afterwards, also after a failure
#   a pin set in the environment wins over the file
#   the vendor files are fetched at their pins, and the tool gets their folder
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
tool_dir="$here/.."

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

REF_FILE=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
REF_ENV=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
SHA_FLUTTER=1111111111111111111111111111111111111111111111111111111111111111
SHA_MDN=2222222222222222222222222222222222222222222222222222222222222222

# The helpers are whuppi/ci's, in the tree beside the package; the package holds
# only its own pins file, and no helper.
ci="$dir/ci/tool"
lock="$ci/support_matrix/lock.sh"
pkg="$dir/pkg"
mkdir -p "$ci/support_matrix/.dart_tool" "$pkg/tool" "$dir/serve/build/package"
cp "$here/lock.sh" "$here/support.sh" "$ci/support_matrix/"
echo '{}' > "$ci/support_matrix/.dart_tool/package_config.json"
cp "$tool_dir/pins.sh" "$ci/pins.sh"
# The fake package's own pin file, in the temporary folder: not the repository's
# versions.env, which only set_kv writes.
pin_file="$pkg/tool/versions"
pin_file="$pin_file.env"
cat > "$pin_file" <<ENV
FLUTTER_PLATFORMS_REF="$REF_FILE"
FLUTTER_PLATFORMS_SHA256="$SHA_FLUTTER"
MDN_BCD_VERSION="9.9.9"
MDN_BCD_SHA256="$SHA_MDN"
ENV

echo "platforms table" > "$dir/serve/supported-platforms.md"
echo '{"browsers":{}}' > "$dir/serve/build/package/data.json"
echo "never extracted" > "$dir/serve/build/package/other.json"
tar -czf "$dir/serve/bcd.tgz" -C "$dir/serve/build" package

# fetch_verified.sh <url> <sha> <dest>, in ci's tree beside lock.sh: logs the call
# and copies the file the URL names; FETCH_FAIL, when it matches the URL, makes the
# download fail.
cat > "$ci/fetch_verified.sh" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$CALL_LOG"
if [ -n "${FETCH_FAIL:-}" ] && [[ "$1" == *"$FETCH_FAIL"* ]]; then echo "download failed: $1" >&2; exit 1; fi
case "$1" in
  *'?format=TEXT') printf 'LIBC {}\n' | base64 > "$3" ;;
  *abilist) echo "GLIBC_2.17 open F" > "$3" ;;
  *.md) cp "$SERVE/supported-platforms.md" "$3" ;;
  *.tgz) cp "$SERVE/bcd.tgz" "$3" ;;
  *) echo "stub fetch: unknown $1" >&2; exit 1 ;;
esac
STUB
# dart.sh <args...>: logs the arguments, the platforms file's text, whether
# the data file holds the member and where the files sat; exits DART_EXIT.
cat > "$dir/dart.sh" <<'STUB'
#!/usr/bin/env bash
echo "dart $*" >> "$CALL_LOG"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --flutter) echo "flutter-text $(cat "$2")" >> "$CALL_LOG"; echo "$(dirname "$2")" > "$WORK_LOG" ;;
    --bcd) echo "bcd-text $(cat "$2")" >> "$CALL_LOG" ;;
  esac
  shift
done
exit "${DART_EXIT:-0}"
STUB

# run [VAR=value ...] -- [lock.sh arguments]: runs the copy in the fake package
# with the stubs, resets the logs, keeps the output in $dir/out and the code in $code.
code=0
run() {
  : > "$dir/calls.log"; rm -f "$dir/work.log"
  local envs=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  code=0
  (cd "$pkg" && env CALL_LOG="$dir/calls.log" WORK_LOG="$dir/work.log" SERVE="$dir/serve" \
      DART="bash $dir/dart.sh" ${envs[@]+"${envs[@]}"} \
      bash "$lock" "$@") > "$dir/out" 2>&1 || code=$?
}
calls() { cat "$dir/calls.log"; }
grepcalls() { grep "$@" "$dir/calls.log"; }
work_gone() { [ -f "$dir/work.log" ] && [ ! -e "$(cat "$dir/work.log")" ]; }

# --- the tool gets both files and the ref --------------------------------

run --
[ "$code" = 0 ] || fail "a plain run exited $code: $(cat "$dir/out")"
grepcalls -q "^dart run .*/tool/support_matrix/bin/support_matrix.dart lock --flutter .*/supported-platforms.md --flutter-ref $REF_FILE --bcd .*/package/data.json\$" \
  || fail "the lock command did not get the two files and the ref: $(calls)"
grepcalls -qx "flutter-text platforms table" || fail "the platforms file was not what the fetch served"
grepcalls -qx 'bcd-text {"browsers":{}}' || fail "the data file was not the tarball's member"
ok "the tool gets the platforms file, the ref and the data file"

grepcalls -qx "fetch https://raw.githubusercontent.com/flutter/website/$REF_FILE/sites/docs/src/content/reference/supported-platforms.md $SHA_FLUTTER" \
  || fail "the platforms file was not fetched by its pinned URL and hash: $(calls)"
grepcalls -qx "fetch https://registry.npmjs.org/@mdn/browser-compat-data/-/browser-compat-data-9.9.9.tgz $SHA_MDN" \
  || fail "the tarball was not fetched by its pinned URL and hash: $(calls)"
ok "both downloads use the pinned URL and hash"

work_gone || fail "the download folder is still there after a run"
ok "the download folder is gone afterwards"

# --- the helpers come from ci's tree; the package holds none ----------------

for helper in pins.sh fetch_verified.sh support_matrix; do
  [ ! -e "$pkg/tool/$helper" ] || fail "the package holds $helper"
done
ok "the package holds neither helper, and the run reads both from ci's tree"

# --- no MDN pin ------------------------------------------------------------

run MDN_BCD_VERSION= --
[ "$code" = 0 ] || fail "a run without the MDN pin exited $code: $(cat "$dir/out")"
if grepcalls -q "tgz"; then fail "a tarball was fetched without MDN_BCD_VERSION"; fi
if grepcalls -q -e "--bcd"; then fail "--bcd was passed without MDN_BCD_VERSION"; fi
ok "without MDN_BCD_VERSION no tarball is fetched and no --bcd is passed"

# --- computed systems: the vendor files are fetched at their pins ----------

run BIONIC_REF=$REF_FILE BIONIC_LIBC_MAP_SHA256=$SHA_FLUTTER BIONIC_LIBM_MAP_SHA256=$SHA_FLUTTER \
  BIONIC_LIBDL_MAP_SHA256=$SHA_FLUTTER BIONIC_LIBC_BP_SHA256=$SHA_FLUTTER \
  BIONIC_LIBM_BP_SHA256=$SHA_FLUTTER BIONIC_LIBDL_BP_SHA256=$SHA_FLUTTER \
  GLIBC_REF=glibc-2.41 GLIBC_X86_64_SHA256=$SHA_MDN GLIBC_AARCH64_SHA256=$SHA_MDN -- 
[ "$code" = 0 ] || fail "a run with the vendor pins exited $code: $(cat "$dir/out")"
grepcalls -qxF "fetch https://android.googlesource.com/platform/bionic/+/$REF_FILE/libc/libc.map.txt?format=TEXT $SHA_FLUTTER" \
  || fail "libc's map file was not fetched at its pin: $(calls)"
grepcalls -qxF "fetch https://android.googlesource.com/platform/bionic/+/$REF_FILE/libc/Android.bp?format=TEXT $SHA_FLUTTER" \
  || fail "libc's Android.bp was not fetched at its pin: $(calls)"
grepcalls -qxF "fetch https://sourceware.org/git/?p=glibc.git;a=blob_plain;hb=refs/tags/glibc-2.41;f=sysdeps/unix/sysv/linux/aarch64/libc.abilist $SHA_MDN" \
  || fail "the aarch64 abilist was not fetched at its tag: $(calls)"
grepcalls -qxF "fetch https://sourceware.org/git/?p=glibc.git;a=blob_plain;hb=refs/tags/glibc-2.41;f=sysdeps/unix/sysv/linux/x86_64/64/libc.abilist $SHA_MDN" \
  || fail "the x86_64 abilist was not fetched at its tag: $(calls)"
grepcalls -q -e "--system .*/system" || fail "the tool did not get the system folder: $(calls)"
ok "the vendor files are fetched by their pinned URL, hash and tag, and the tool gets their folder"

# --- further arguments -----------------------------------------------------

run -- --model "some path/model.yaml" --no-cache
[ "$code" = 0 ] || fail "a run with arguments exited $code: $(cat "$dir/out")"
grepcalls -q -e "--model some path/model.yaml --no-cache\$" || fail "the further arguments were not passed on last: $(calls)"
ok "further arguments are passed on"

# --- a bad ref -------------------------------------------------------------

run FLUTTER_PLATFORMS_REF=main --
[ "$code" = 2 ] || fail "a branch name as ref exited $code, not 2"
grep -q "FLUTTER_PLATFORMS_REF" "$dir/out" || fail "the message does not name the key: $(cat "$dir/out")"
[ ! -s "$dir/calls.log" ] || fail "something ran after a bad ref: $(calls)"

run FLUTTER_PLATFORMS_REF=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA --
[ "$code" = 2 ] || fail "an upper-case ref exited $code, not 2"
[ ! -s "$dir/calls.log" ] || fail "something ran after a bad ref: $(calls)"
ok "a malformed ref exits 2 before any fetch, naming the key"

# --- no ref: no Flutter file -------------------------------------------------

run FLUTTER_PLATFORMS_REF= --
[ "$code" = 0 ] || fail "a run without the ref exited $code: $(cat "$dir/out")"
if grepcalls -q "flutter/website"; then fail "Flutter's file was fetched without a ref: $(calls)"; fi
if grepcalls -q -e "--flutter"; then fail "--flutter was passed without a ref: $(calls)"; fi
ok "without FLUTTER_PLATFORMS_REF no Flutter file is fetched or passed"

# --- a failed fetch --------------------------------------------------------

run FETCH_FAIL=supported-platforms --
[ "$code" != 0 ] || fail "a failed platforms download exited 0"
if grepcalls -q "^dart "; then fail "the tool ran after a failed download"; fi

run FETCH_FAIL=browser-compat-data --
[ "$code" != 0 ] || fail "a failed tarball download exited 0"
if grepcalls -q "^dart "; then fail "the tool ran after a failed tarball download"; fi
ok "a failed fetch stops before the tool runs"

# --- the tool's exit code and the folder after a failure --------------------

run DART_EXIT=7 --
[ "$code" = 7 ] || fail "the tool's exit code 7 came out as $code"
work_gone || fail "the download folder is still there after the tool failed"
ok "the tool's exit code is the script's, and the folder is gone"

# --- the environment wins ----------------------------------------------------

run "FLUTTER_PLATFORMS_REF=$REF_ENV" -- 
[ "$code" = 0 ] || fail "a run with a ref in the environment exited $code: $(cat "$dir/out")"
grepcalls -q -e "--flutter-ref $REF_ENV " || fail "the environment's ref did not win: $(calls)"
grepcalls -q "/flutter/website/$REF_ENV/" || fail "the environment's ref was not fetched: $(calls)"
ok "a pin set in the environment wins over the file"

# --- a pins file named by SUPPORT_LOCK_PINS ----------------------------------

printf 'FLUTTER_PLATFORMS_REF="%s"\nFLUTTER_PLATFORMS_SHA256="%s"\n' "$REF_ENV" "$SHA_FLUTTER" > "$dir/other.env"
run SUPPORT_LOCK_PINS="$dir/other.env" --
[ "$code" = 0 ] || fail "a run with SUPPORT_LOCK_PINS exited $code: $(cat "$dir/out")"
grepcalls -q -e "--flutter-ref $REF_ENV\$" || fail "SUPPORT_LOCK_PINS did not name the ref: $(calls)"
ok "SUPPORT_LOCK_PINS names the pins file the run reads"
echo "lock_test: all cases pass"
