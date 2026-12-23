#!/usr/bin/env bash
# Proves tool/ci/shared_pins.sh offline. A stub stands in for curl through the
# script's own override (SHARED_PINS_CURL): it serves canned answers by address, logs
# every address it is asked and fails for an address it holds no answer for.
# Nothing touches the network. Covers:
#   apply     each group moves (pana; mdn-bcd with the tarball's own sha256;
#             flutter-platforms with the raw file's sha256) and prints its move;
#             the default file under the current folder
#   absent    a group whose key is not in the file is untouched and its upstream
#             is never asked; a sha256 key the file lacks is never written
#   no move   an older or equal version is never written (no downgrade)
#   check     prints the moves and writes nothing
#   refused   a tarball that does not match dist.integrity leaves both keys and
#             exits 1; a malformed upstream version is refused by set_kv, leaves
#             the file and exits 1, and its other groups still run
#   silent    an upstream that fails leaves the file, warns and exits 0
#   token     GH_TOKEN goes to api.github.com only
#   floors    one HEAD request per floor asset whose hash key is present, a line
#             each, exit 1 for a gone asset (404, 410), a warning only for any
#             other answer; nothing downloaded or written; check and apply never
#             touch a *_FLOOR_* key
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/shared_pins.sh"
# shellcheck source=/dev/null
source "$here/lib.sh"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/serve"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# curl stub: the last argument is the address; the answer is the file named
# for it under $SERVE, to stdout or to the file after -o.
cat > "$dir/bin/curl" <<'STUB'
#!/usr/bin/env bash
out=""
hdr=""
prev=""
for a in "$@"; do
  [ "$prev" = -o ] && out="$a"
  [ "$prev" = -D ] && hdr="$a"
  prev="$a"
  url="$a"
done
printf '%s\n' "$*" >> "$ASKED"
src="$SERVE/$(printf '%s' "$url" | tr -c 'A-Za-z0-9' _)"
[ -f "$src" ] || exit 22
if [ -n "$hdr" ]; then if [ -f "$src.h" ]; then cp "$src.h" "$hdr"; else : > "$hdr"; fi; fi
if [ -n "$out" ]; then cp "$src" "$out"; else cat "$src"; fi
STUB
chmod +x "$dir/bin/curl"

serve() {  # address file: the answer for that address
  cp "$2" "$SERVE/$(printf '%s' "$1" | tr -c 'A-Za-z0-9' _)"
}
text() {  # address text
  printf '%s' "$2" > "$dir/answer"
  serve "$1" "$dir/answer"
}

PANA_URL="https://pub.dev/api/packages/pana"
NPM_URL="https://registry.npmjs.org/@mdn/browser-compat-data/latest"
COMMITS_URL="https://api.github.com/repos/flutter/website/commits?path=sites/docs/src/content/reference/supported-platforms.md&per_page=1"
new_ref=$(printf 'a%.0s' $(seq 1 40))
old_ref=$(printf '1%.0s' $(seq 1 40))
RAW_URL="https://raw.githubusercontent.com/flutter/website/$new_ref/sites/docs/src/content/reference/supported-platforms.md"
old_sha=$(printf 'e%.0s' $(seq 1 64))

# the tarball the registry "serves", and the integrity it states for it
mkdir -p "$dir/pkg/package"
echo '{"chrome": {}}' > "$dir/pkg/package/data.json"
tar -czf "$dir/bcd.tgz" -C "$dir/pkg" package
bcd_sha=$(sha256_file "$dir/bcd.tgz")
bcd_integrity="sha512-$(openssl dgst -sha512 -binary < "$dir/bcd.tgz" | openssl base64 -A)"
printf 'platform table\n' > "$dir/platforms.md"
platforms_sha=$(sha256_file "$dir/platforms.md")

reset_serve() {  # every upstream answers with a newer value
  SERVE="$dir/serve"; export SERVE
  rm -rf "$SERVE"; mkdir -p "$SERVE"
  text "$PANA_URL" '{"name":"pana","latest":{"version":"0.23.19","archive_url":"x"}}'
  text "$NPM_URL" "{\"version\":\"8.1.12\",\"dist\":{\"integrity\":\"$bcd_integrity\",\"tarball\":\"x\"}}"
  serve "https://registry.npmjs.org/@mdn/browser-compat-data/-/browser-compat-data-8.1.12.tgz" "$dir/bcd.tgz"
  text "$COMMITS_URL" "[{\"sha\":\"$new_ref\",\"commit\":{\"message\":\"m\"}}]"
  serve "$RAW_URL" "$dir/platforms.md"
}

fresh() {  # the file every case starts from
  cat > "$dir/pins.env" <<EOF
# pins
PANA_VERSION="0.23.1"
MDN_BCD_VERSION="8.0.0"
MDN_BCD_SHA256="$old_sha"
FLUTTER_PLATFORMS_REF="$old_ref"
FLUTTER_PLATFORMS_SHA256="$old_sha"
OTHER="x"
EOF
  cp "$dir/pins.env" "$dir/before"
  : > "$dir/asked"
}

run() {  # args of the script; sets $status, $dir/out (stdout), $dir/err
  status=0
  ( cd "$dir" && env ASKED="$dir/asked" SERVE="$SERVE" SHARED_PINS_CURL="$dir/bin/curl" PATH="$PATH" bash "$script" "$@" > "$dir/out" 2> "$dir/err" ) || status=$?
}

has() { grep -qF -- "$2" "$1" || { echo "--- $1:" >&2; cat "$1" >&2; fail "'$2' not found in $1"; }; }
hasnt() { if grep -qF -- "$2" "$1"; then fail "'$2' found in $1"; fi; }
line_of() { grep "^$1=" "$dir/pins.env" | sed -n 1p; }
unchanged() { cmp -s "$dir/before" "$dir/pins.env" || { diff "$dir/before" "$dir/pins.env" >&2 || true; fail "$1: the file changed"; }; }

# --- apply: each group moves ---------------------------------------------

reset_serve; fresh
run apply "$dir/pins.env"
[ "$status" = 0 ] || { cat "$dir/err" >&2; fail "apply exited $status"; }
has "$dir/out" "pana: 0.23.1 -> 0.23.19"
has "$dir/out" "mdn-bcd: 8.0.0 -> 8.1.12"
has "$dir/out" "flutter-platforms: $old_ref -> $new_ref"
[ "$(line_of PANA_VERSION)" = 'PANA_VERSION="0.23.19"' ] || fail "pana not written"
[ "$(line_of MDN_BCD_VERSION)" = 'MDN_BCD_VERSION="8.1.12"' ] || fail "mdn version not written"
[ "$(line_of MDN_BCD_SHA256)" = "MDN_BCD_SHA256=\"$bcd_sha\"" ] || fail "mdn sha256 is not the tarball's"
[ "$(line_of FLUTTER_PLATFORMS_REF)" = "FLUTTER_PLATFORMS_REF=\"$new_ref\"" ] || fail "ref not written"
[ "$(line_of FLUTTER_PLATFORMS_SHA256)" = "FLUTTER_PLATFORMS_SHA256=\"$platforms_sha\"" ] || fail "platforms sha256 is not the raw file's"
[ "$(line_of OTHER)" = 'OTHER="x"' ] || fail "an unrelated key changed"
has "$dir/pins.env" "# pins"
ok "apply moves each group, writes the tarball's and the raw file's own sha256 and prints each move"

# --- the default file ------------------------------------------------------

reset_serve; fresh
mkdir -p "$dir/pkg-root/tool"
cp "$dir/pins.env" "$dir/pkg-root/tool/versions.env"
status=0
( cd "$dir/pkg-root" && env ASKED="$dir/asked" SERVE="$SERVE" SHARED_PINS_CURL="$dir/bin/curl" bash "$script" apply > "$dir/out" 2> "$dir/err" ) || status=$?
[ "$status" = 0 ] || fail "default file: exit $status"
grep -q '^PANA_VERSION="0.23.19"$' "$dir/pkg-root/tool/versions.env" || fail "the default file tool/versions.env was not moved"
ok "with no file argument the script moves tool/versions.env under the current folder"

# --- a group whose key is absent -------------------------------------------

reset_serve; fresh
printf 'PANA_VERSION="0.23.1"\nOTHER="x"\n' > "$dir/pins.env"
cp "$dir/pins.env" "$dir/before"
run apply "$dir/pins.env"
[ "$status" = 0 ] || fail "absent keys: exit $status"
has "$dir/pins.env" 'PANA_VERSION="0.23.19"'
hasnt "$dir/pins.env" MDN_BCD
hasnt "$dir/pins.env" FLUTTER_PLATFORMS
hasnt "$dir/asked" registry.npmjs.org
hasnt "$dir/asked" github.com
hasnt "$dir/asked" githubusercontent.com
has "$dir/asked" pub.dev
ok "a group whose key is absent is untouched and its upstream is never asked"

reset_serve; fresh
printf 'MDN_BCD_VERSION="8.0.0"\nFLUTTER_PLATFORMS_REF="%s"\n' "$old_ref" > "$dir/pins.env"
run apply "$dir/pins.env"
[ "$status" = 0 ] || fail "lone version keys: exit $status"
has "$dir/pins.env" 'MDN_BCD_VERSION="8.1.12"'
hasnt "$dir/pins.env" SHA256
has "$dir/pins.env" "FLUTTER_PLATFORMS_REF=\"$new_ref\""
hasnt "$dir/asked" pub.dev
ok "a sha256 key the file lacks is never written"

# --- no downgrade ------------------------------------------------------------

reset_serve; fresh
text "$PANA_URL" '{"latest":{"version":"0.23.1"}}'
text "$NPM_URL" "{\"version\":\"7.9.9\",\"dist\":{\"integrity\":\"$bcd_integrity\"}}"
text "$COMMITS_URL" "[{\"sha\":\"$old_ref\"}]"
run apply "$dir/pins.env"
[ "$status" = 0 ] || fail "no downgrade: exit $status"
unchanged "no downgrade"
[ ! -s "$dir/out" ] || fail "no downgrade: printed a move: $(cat "$dir/out")"
hasnt "$dir/asked" ".tgz"
hasnt "$dir/asked" "raw.githubusercontent.com"
ok "an equal or older version, and an unchanged commit, are never written or downloaded"

# --- check writes nothing ------------------------------------------------------

reset_serve; fresh
run check "$dir/pins.env"
[ "$status" = 0 ] || fail "check: exit $status"
unchanged "check"
has "$dir/out" "pana: 0.23.1 -> 0.23.19"
has "$dir/out" "mdn-bcd: 8.0.0 -> 8.1.12"
has "$dir/out" "flutter-platforms: $old_ref -> $new_ref"
ok "check prints the moves and writes nothing"

# --- a wrong integrity ------------------------------------------------------------

reset_serve; fresh
text "$NPM_URL" '{"version":"8.1.12","dist":{"integrity":"sha512-AAAA"}}'
run apply "$dir/pins.env"
[ "$status" = 1 ] || fail "integrity mismatch: exit $status, expected 1"
[ "$(line_of MDN_BCD_VERSION)" = 'MDN_BCD_VERSION="8.0.0"' ] || fail "the mdn version moved on a wrong integrity"
[ "$(line_of MDN_BCD_SHA256)" = "MDN_BCD_SHA256=\"$old_sha\"" ] || fail "the mdn sha256 moved on a wrong integrity"
has "$dir/err" "does not match the registry's integrity"
has "$dir/pins.env" 'PANA_VERSION="0.23.19"'
has "$dir/pins.env" "FLUTTER_PLATFORMS_REF=\"$new_ref\""
ok "a tarball that does not match dist.integrity leaves both BCD keys, exits 1 and the other groups still move"

reset_serve; fresh
text "$NPM_URL" '{"version":"8.1.12","dist":{}}'
run apply "$dir/pins.env"
[ "$status" = 1 ] || fail "no integrity: exit $status, expected 1"
[ "$(line_of MDN_BCD_SHA256)" = "MDN_BCD_SHA256=\"$old_sha\"" ] || fail "the mdn sha256 moved with no integrity stated"
ok "an answer with no integrity is refused like a mismatch"

# --- an upstream that fails ----------------------------------------------------------

reset_serve; fresh
rm -f "$SERVE"/*
run apply "$dir/pins.env"
[ "$status" = 0 ] || fail "silent upstream: exit $status"
unchanged "silent upstream"
has "$dir/err" "pub.dev did not answer"
has "$dir/err" "the npm registry did not answer"
has "$dir/err" "GitHub did not answer"
ok "an upstream that does not answer leaves its group, warns and exits 0"

reset_serve; fresh
rm -f "$SERVE/$(printf '%s' "https://registry.npmjs.org/@mdn/browser-compat-data/-/browser-compat-data-8.1.12.tgz" | tr -c 'A-Za-z0-9' _)"
rm -f "$SERVE/$(printf '%s' "$RAW_URL" | tr -c 'A-Za-z0-9' _)"
run apply "$dir/pins.env"
[ "$status" = 0 ] || fail "failed download: exit $status"
[ "$(line_of MDN_BCD_VERSION)" = 'MDN_BCD_VERSION="8.0.0"' ] || fail "mdn moved with no tarball"
[ "$(line_of FLUTTER_PLATFORMS_REF)" = "FLUTTER_PLATFORMS_REF=\"$old_ref\"" ] || fail "the ref moved with no file"
has "$dir/pins.env" 'PANA_VERSION="0.23.19"'
ok "a download that fails leaves its group alone and exits 0"

# --- a malformed upstream version ------------------------------------------------------

reset_serve; fresh
text "$PANA_URL" "{\"latest\":{\"version\":\"9.9.9;touch $dir/pwned\"}}"
run apply "$dir/pins.env"
[ "$status" = 1 ] || fail "malformed version: exit $status, expected 1"
[ "$(line_of PANA_VERSION)" = 'PANA_VERSION="0.23.1"' ] || fail "a malformed version was written"
[ ! -e "$dir/pwned" ] || fail "a malformed version ran"
has "$dir/err" "set_kv: refusing malformed version"
has "$dir/pins.env" 'MDN_BCD_VERSION="8.1.12"'
ok "a malformed upstream version is refused by set_kv, nothing is written for it, and the other groups still move"

reset_serve; fresh
text "$NPM_URL" "{\"version\":\"9.0.0/../x\",\"dist\":{\"integrity\":\"$bcd_integrity\"}}"
run apply "$dir/pins.env"
[ "$status" = 1 ] || fail "malformed registry version: exit $status, expected 1"
hasnt "$dir/asked" "9.0.0/../x"
ok "a malformed registry version is refused before it is put in an address"

# --- GH_TOKEN --------------------------------------------------------------------------

reset_serve; fresh
status=0
( cd "$dir" && env GH_TOKEN=tok123 ASKED="$dir/asked" SERVE="$SERVE" SHARED_PINS_CURL="$dir/bin/curl" bash "$script" apply "$dir/pins.env" > "$dir/out" 2> "$dir/err" ) || status=$?
[ "$status" = 0 ] || fail "token: exit $status"
has "$dir/asked" "Bearer tok123"
[ "$(grep -c 'Bearer' "$dir/asked")" = 1 ] || fail "the token went to more than one address"
grep -F 'Bearer' "$dir/asked" | grep -F 'api.github.com' > /dev/null || fail "the token went to an address that is not api.github.com"
ok "GH_TOKEN is sent to api.github.com only"

# --- the floor builds ------------------------------------------------------------------------
# A second stub answers a HEAD request: it logs the arguments and prints the
# status code the test set for the address (000 and a failing exit for none).

cat > "$dir/bin/curl-head" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do url="$a"; done
printf '%s\n' "$*" >> "$ASKED"
f="$HEADS/$(printf '%s' "$url" | tr -c 'A-Za-z0-9' _)"
if [ -f "$f" ]; then cat "$f"; else printf '000'; exit 7; fi
STUB
chmod +x "$dir/bin/curl-head"

HEADS="$dir/heads"
head_code() {  # address code
  mkdir -p "$HEADS"
  printf '%s' "$2" > "$HEADS/$(printf '%s' "$1" | tr -c 'A-Za-z0-9' _)"
}
run_floors() {  # args after the mode; sets $status, $dir/out, $dir/err
  status=0
  ( cd "$dir" && env ASKED="$dir/asked" HEADS="$HEADS" SHARED_PINS_CURL="$dir/bin/curl-head" PATH="$PATH" bash "$script" floors "$@" > "$dir/out" 2> "$dir/err" ) || status=$?
}

cft="https://storage.googleapis.com/chrome-for-testing-public/115.0.5790.170"
ffs="https://archive.mozilla.org/pub/firefox/releases/126.0"
gds="https://github.com/mozilla/geckodriver/releases/download/v0.34.0"
floor_urls="
$cft/linux64/chrome-linux64.zip
$cft/mac-arm64/chrome-mac-arm64.zip
$cft/win64/chrome-win64.zip
$cft/mac-x64/chrome-mac-x64.zip
$cft/mac-x64/chromedriver-mac-x64.zip
$cft/linux64/chromedriver-linux64.zip
$cft/mac-arm64/chromedriver-mac-arm64.zip
$cft/win64/chromedriver-win64.zip
$ffs/linux-x86_64/en-US/firefox-126.0.tar.bz2
$ffs/mac/en-US/Firefox%20126.0.dmg
$ffs/win64/en-US/Firefox%20Setup%20126.0.exe
$gds/geckodriver-v0.34.0-linux64.tar.gz
$gds/geckodriver-v0.34.0-macos-aarch64.tar.gz
$gds/geckodriver-v0.34.0-win64.zip"

floor_file() {  # the file every floor case starts from, with every hash key
  {
    echo '# pins'
    echo 'PANA_VERSION="0.23.1"'
    echo 'CHROME_FLOOR_VERSION="115.0.5790.170"'
    for p in LINUX_X64 MACOS_ARM64 WINDOWS_X64; do
      echo "CHROME_FLOOR_SHA256_$p=\"$old_sha\""
      echo "CHROMEDRIVER_FLOOR_SHA256_$p=\"$old_sha\""
      echo "GECKODRIVER_FLOOR_SHA256_$p=\"$old_sha\""
    done
    # An Intel Mac pins Chrome alone: its Firefox and geckodriver are the
    # universal files of the other Mac keys.
    echo "CHROME_FLOOR_SHA256_MACOS_X64=\"$old_sha\""
    echo "CHROMEDRIVER_FLOOR_SHA256_MACOS_X64=\"$old_sha\""
    echo 'FIREFOX_FLOOR_VERSION="126.0"'
    echo 'GECKODRIVER_FLOOR_VERSION="0.34.0"'
    for p in LINUX_X64 MACOS WINDOWS_X64; do echo "FIREFOX_FLOOR_SHA256_$p=\"$old_sha\""; done
  } > "$dir/pins.env"
  cp "$dir/pins.env" "$dir/before"
  : > "$dir/asked"
}
floors_up() {  # every floor address answers 200
  rm -rf "$HEADS"
  for u in $floor_urls; do head_code "$u" 200; done
}

floor_file; floors_up
run_floors "$dir/pins.env"
[ "$status" = 0 ] || { cat "$dir/err" >&2; fail "floors: exit $status"; }
[ "$(wc -l < "$dir/out" | tr -d ' ')" = 14 ] || { cat "$dir/out" >&2; fail "floors: expected one line per asset (14)"; }
has "$dir/out" "chrome LINUX_X64 ok (200)"
has "$dir/out" "chromedriver WINDOWS_X64 ok (200)"
has "$dir/out" "firefox MACOS ok (200)"
has "$dir/out" "chrome MACOS_X64 ok (200)"
has "$dir/out" "chromedriver MACOS_X64 ok (200)"
has "$dir/out" "geckodriver MACOS_ARM64 ok (200)"
has "$dir/asked" "$ffs/linux-x86_64/en-US/firefox-126.0.tar.bz2"
hasnt "$dir/asked" "firefox-126.0.tar.xz"
unchanged "floors"
[ "$(wc -l < "$dir/asked" | tr -d ' ')" = 14 ] || fail "floors: expected fourteen requests"
[ "$(grep -c -- '-sSIL' "$dir/asked")" = 14 ] || fail "floors: a request was not a HEAD request"
[ "$(grep -c -- '-o /dev/null' "$dir/asked")" = 14 ] || fail "floors: a request wrote a file"
hasnt "$dir/asked" pub.dev
hasnt "$dir/asked" registry.npmjs.org
ok "floors sends one HEAD request per asset at the capability's address, prints a line each, and downloads and writes nothing"

# A Chrome floor from the Chromium snapshots is asked at the snapshot address.
{
  echo 'CHROME_FLOOR_VERSION="92.0.4515.0"'
  echo 'CHROME_FLOOR_POSITION="885264"'
  echo "CHROME_FLOOR_SHA256_LINUX_X64=\"$old_sha\""
  echo "CHROMEDRIVER_FLOOR_SHA256_LINUX_X64=\"$old_sha\""
} > "$dir/pins.env"
cp "$dir/pins.env" "$dir/before"
: > "$dir/asked"
rm -rf "$HEADS"
snap="https://storage.googleapis.com/chromium-browser-snapshots/Linux_x64/885264"
head_code "$snap/chrome-linux.zip" 200
head_code "$snap/chromedriver_linux64.zip" 200
run_floors "$dir/pins.env"
[ "$status" = 0 ] || { cat "$dir/err" >&2; fail "snapshot floor: exit $status"; }
has "$dir/asked" "$snap/chrome-linux.zip"
has "$dir/asked" "$snap/chromedriver_linux64.zip"
hasnt "$dir/asked" chrome-for-testing-public
unchanged "snapshot floor"
ok "floors asks a snapshot floor at the snapshot address"

floor_file; floors_up
head_code "$ffs/mac/en-US/Firefox%20126.0.dmg" 404
head_code "$cft/win64/chromedriver-win64.zip" 410
run_floors "$dir/pins.env"
[ "$status" = 1 ] || fail "a gone asset: exit $status, expected 1"
has "$dir/out" "firefox MACOS gone upstream (404)"
has "$dir/out" "chromedriver WINDOWS_X64 gone upstream (410)"
has "$dir/out" "chrome LINUX_X64 ok (200)"
has "$dir/err" "firefox MACOS gone upstream (404)"
unchanged "a gone asset"
ok "an asset that is gone (404 or 410) exits 1 and the others are still listed"

floor_file; floors_up
head_code "$cft/linux64/chrome-linux64.zip" 503
rm -f "$HEADS/$(printf '%s' "$ffs/win64/en-US/Firefox%20Setup%20126.0.exe" | tr -c 'A-Za-z0-9' _)"
run_floors "$dir/pins.env"
[ "$status" = 0 ] || { cat "$dir/err" >&2; fail "an unchecked asset: exit $status, expected 0"; }
has "$dir/out" "chrome LINUX_X64 not checked (503)"
has "$dir/out" "firefox WINDOWS_X64 not checked (000)"
has "$dir/err" "not known to be gone"
ok "a server error or no answer is not a gone asset: a warning, exit 0"

floor_file
printf 'CHROME_FLOOR_VERSION="115.0.5790.170"\nCHROME_FLOOR_SHA256_LINUX_X64="%s"\nFIREFOX_FLOOR_SHA256_LINUX_X64="%s"\nOTHER="x"\n' "$old_sha" "$old_sha" > "$dir/pins.env"
cp "$dir/pins.env" "$dir/before"
floors_up
run_floors "$dir/pins.env"
[ "$status" = 0 ] || fail "partial floors: exit $status"
[ "$(wc -l < "$dir/asked" | tr -d ' ')" = 1 ] || { cat "$dir/asked" >&2; fail "partial floors: expected one request"; }
has "$dir/asked" "$cft/linux64/chrome-linux64.zip"
unchanged "partial floors"
ok "an asset with no hash key, and a floor with no version key, is never asked"

printf 'PANA_VERSION="0.23.1"\n' > "$dir/pins.env"
: > "$dir/asked"
run_floors "$dir/pins.env"
[ "$status" = 0 ] && [ ! -s "$dir/out" ] && [ ! -s "$dir/asked" ] || fail "no floors: asked something or printed a line"
ok "a file with no floor keys asks nothing and exits 0"

for mode in check apply; do
  reset_serve; floor_file
  status=0
  ( cd "$dir" && env ASKED="$dir/asked" SERVE="$SERVE" SHARED_PINS_CURL="$dir/bin/curl" bash "$script" "$mode" "$dir/pins.env" > "$dir/out" 2> "$dir/err" ) || status=$?
  [ "$status" = 0 ] || { cat "$dir/err" >&2; fail "$mode with floor keys: exit $status"; }
  [ "$(grep -c 'FLOOR' "$dir/pins.env")" = 17 ] || fail "$mode: a floor key was removed or added"
  [ "$(grep 'FLOOR' "$dir/pins.env")" = "$(grep 'FLOOR' "$dir/before")" ] || fail "$mode: a floor key changed"
  hasnt "$dir/asked" storage.googleapis.com
  hasnt "$dir/asked" archive.mozilla.org
done
has "$dir/pins.env" 'PANA_VERSION="0.23.19"'
ok "check and apply never touch or ask about a floor key, and apply still moves the other pins"

# --- platform/bionic and glibc: the pins the android and linux floors read ----

bionic_head=$(printf 'b%.0s' $(seq 1 40))
bionic_paths="libc/libc.map.txt libm/libm.map.txt libdl/libdl.map.txt libc/Android.bp libm/Android.bp libdl/Android.bp"
bionic_key() {  # path -> the key the group pins its base64 sha256 under
  case "$1" in
    libc/libc.map.txt) echo BIONIC_LIBC_MAP_SHA256 ;; libm/libm.map.txt) echo BIONIC_LIBM_MAP_SHA256 ;;
    libdl/libdl.map.txt) echo BIONIC_LIBDL_MAP_SHA256 ;; libc/Android.bp) echo BIONIC_LIBC_BP_SHA256 ;;
    libm/Android.bp) echo BIONIC_LIBM_BP_SHA256 ;; libdl/Android.bp) echo BIONIC_LIBDL_BP_SHA256 ;;
  esac
}
vendor_file() { echo "$dir/vendor_$(printf '%s' "$1" | tr / _)"; }
abilist_base="https://sourceware.org/git/?p=glibc.git;a=blob_plain;hb=refs/tags/glibc-2.42"
tags_page1="https://api.github.com/repos/bminor/glibc/tags?per_page=100"
tags_page2="https://api.github.com/repos/bminor/glibc/tags?per_page=100&page=2"
vline() { grep "^$1=" "$dir/vendor.env" | sed -n 1p; }

reset_vendor() {  # the head of bionic, the vendor texts at it, and glibc's tags and abilists
  SERVE="$dir/serve"; export SERVE
  rm -rf "$SERVE"; mkdir -p "$SERVE"
  text "https://android.googlesource.com/platform/bionic/+/refs/heads/main?format=JSON" ")]}'
{\"commit\":\"$bionic_head\"}"
  for p in $bionic_paths; do
    printf 'vendor text of %s\n' "$p" > "$(vendor_file "$p")"
    serve "https://android.googlesource.com/platform/bionic/+/$bionic_head/$p?format=TEXT" "$(vendor_file "$p")"
  done
  # The newest tag is on page 2: page 1 links to it, and page 2 has no next link.
  text "$tags_page1" '[{"name":"glibc-2.9"},{"name":"glibc-2.40"},{"name":"other"}]'
  printf 'Link: <%s>; rel="next", <%s>; rel="last"\n' "$tags_page2" "$tags_page2" > "$dir/page1.h"
  cp "$dir/page1.h" "$SERVE/$(printf '%s' "$tags_page1" | tr -c 'A-Za-z0-9' _).h"
  text "$tags_page2" '[{"name":"glibc-2.41"},{"name":"glibc-2.42"}]'
  printf 'GLIBC_2.17 open F\n' > "$dir/x86.abilist"
  printf 'GLIBC_2.2.5 open F\n' > "$dir/aarch.abilist"
  serve "$abilist_base;f=sysdeps/unix/sysv/linux/x86_64/64/libc.abilist" "$dir/x86.abilist"
  serve "$abilist_base;f=sysdeps/unix/sysv/linux/aarch64/libc.abilist" "$dir/aarch.abilist"
}

fresh_vendor() {  # a file whose pins are all old; $1 is the sha each bionic key holds
  cat > "$dir/vendor.env" <<EOF
BIONIC_REF="$old_ref"
BIONIC_LIBC_MAP_SHA256="$1"
BIONIC_LIBM_MAP_SHA256="$1"
BIONIC_LIBDL_MAP_SHA256="$1"
BIONIC_LIBC_BP_SHA256="$1"
BIONIC_LIBM_BP_SHA256="$1"
BIONIC_LIBDL_BP_SHA256="$1"
GLIBC_REF="glibc-2.40"
GLIBC_X86_64_SHA256="$old_sha"
GLIBC_AARCH64_SHA256="$old_sha"
EOF
  cp "$dir/vendor.env" "$dir/before"
  : > "$dir/asked"
}

reset_vendor; fresh_vendor "$old_sha"
run apply "$dir/vendor.env"
[ "$status" = 0 ] || { cat "$dir/err" >&2; fail "apply of the vendor groups exited $status"; }
has "$dir/out" "bionic: $old_ref -> $bionic_head"
has "$dir/out" "glibc: glibc-2.40 -> glibc-2.42"
[ "$(vline BIONIC_REF)" = "BIONIC_REF=\"$bionic_head\"" ] || fail "bionic ref not written"
for p in $bionic_paths; do
  k=$(bionic_key "$p")
  [ "$(vline "$k")" = "$k=\"$(sha256_file "$(vendor_file "$p")")\"" ] || fail "$k is not the base64 text's sha256"
done
[ "$(vline GLIBC_REF)" = 'GLIBC_REF="glibc-2.42"' ] || fail "glibc ref not written"
[ "$(vline GLIBC_X86_64_SHA256)" = "GLIBC_X86_64_SHA256=\"$(sha256_file "$dir/x86.abilist")\"" ] || fail "x86_64 abilist sha256 is not the raw file's"
ok "apply moves the bionic and glibc pins, each sha256 of the text or file the server sends"

# a head that moves over the same texts writes nothing for bionic
reset_vendor
for p in $bionic_paths; do printf 'vendor text of %s\n' "$p" > "$(vendor_file "$p")"; done
fresh_vendor "$(sha256_file "$(vendor_file libc/libc.map.txt)")"
cat > "$dir/vendor.env" <<EOF
BIONIC_REF="$old_ref"
$(for p in $bionic_paths; do printf '%s="%s"\n' "$(bionic_key "$p")" "$(sha256_file "$(vendor_file "$p")")"; done)
GLIBC_REF="glibc-2.42"
GLIBC_X86_64_SHA256="$(sha256_file "$dir/x86.abilist")"
GLIBC_AARCH64_SHA256="$(sha256_file "$dir/aarch.abilist")"
EOF
cp "$dir/vendor.env" "$dir/before"
run apply "$dir/vendor.env"
[ "$status" = 0 ] || fail "apply with an unchanged bionic exited $status"
hasnt "$dir/out" "bionic:"
cmp -s "$dir/before" "$dir/vendor.env" || fail "an unchanged bionic: the file changed"
ok "a bionic head over unchanged texts writes nothing, and a glibc at its newest tag is left alone"

# the tag pages carry the token when one is set, and none when it is not
reset_vendor; fresh_vendor "$old_sha"
export GH_TOKEN=tok456
run apply "$dir/vendor.env"
unset GH_TOKEN
[ "$status" = 0 ] || fail "a token run of the tags exited $status"
grep -F "tags?per_page=100" "$dir/asked" | grep -F "Bearer tok456" > /dev/null \
  || fail "the first tag page was not asked with the token: $(cat "$dir/asked")"
grep -F "page=2" "$dir/asked" | grep -F "Bearer tok456" > /dev/null \
  || fail "the second tag page was not asked with the token"
reset_vendor; fresh_vendor "$old_sha"
run apply "$dir/vendor.env"
[ "$status" = 0 ] || fail "an anonymous run of the tags exited $status"
grep -F "tags?per_page=100" "$dir/asked" > "$dir/tags.asked" || true
if grep -q Bearer "$dir/tags.asked"; then fail "the tag page was asked with a token that is not set"; fi
ok "the tag pages carry GH_TOKEN when it is set, and no token when it is not"

# a second page of the tags that does not answer: glibc is left alone, never moved to an older tag
reset_vendor; fresh_vendor "$old_sha"
rm -f "$SERVE/$(printf '%s' "$tags_page2" | tr -c 'A-Za-z0-9' _)"
run apply "$dir/vendor.env"
[ "$status" = 0 ] || fail "an unanswering second tag page exited $status"
has "$dir/err" "glibc: a page of GitHub's tags did not download, left alone"
hasnt "$dir/out" "glibc:"
[ "$(vline GLIBC_REF)" = 'GLIBC_REF="glibc-2.40"' ] || fail "glibc ref moved on a partial tag list"
ok "a tag page that does not answer leaves glibc alone and warns"

# googlesource does not answer: the bionic group is left alone and warned
reset_vendor; rm -f "$SERVE/$(printf '%s' "https://android.googlesource.com/platform/bionic/+/refs/heads/main?format=JSON" | tr -c 'A-Za-z0-9' _)"
fresh_vendor "$old_sha"
run apply "$dir/vendor.env"
[ "$status" = 0 ] || fail "an unanswering googlesource exited $status"
has "$dir/err" "bionic: googlesource did not answer, left alone"
[ "$(vline BIONIC_REF)" = "BIONIC_REF=\"$old_ref\"" ] || fail "bionic ref moved without an answer"
ok "an unanswering googlesource leaves the bionic pins and warns"

# --- usage --------------------------------------------------------------------------------

run bogus "$dir/pins.env"
[ "$status" = 2 ] || fail "an unknown mode exited $status, expected 2"
run apply "$dir/no-such-file"
[ "$status" = 2 ] || fail "a missing file exited $status, expected 2"
ok "an unknown mode or a missing file exits 2"
echo "shared_pins_test: all cases pass"
