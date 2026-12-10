#!/usr/bin/env bash
# Proves tool/ci/fleet_pins.sh offline. A stub stands in for curl through the
# script's own seam (FLEET_PINS_CURL): it serves canned answers by address, logs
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
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/fleet_pins.sh"
# shellcheck source=/dev/null
source "$here/../lib.sh"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/serve"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# curl stand-in: the last argument is the address; the answer is the file named
# for it under $SERVE, to stdout or to the file after -o.
cat > "$dir/bin/curl" <<'STUB'
#!/usr/bin/env bash
out=""
prev=""
for a in "$@"; do
  [ "$prev" = -o ] && out="$a"
  prev="$a"
  url="$a"
done
printf '%s\n' "$*" >> "$ASKED"
src="$SERVE/$(printf '%s' "$url" | tr -c 'A-Za-z0-9' _)"
[ -f "$src" ] || exit 22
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
  ( cd "$dir" && env ASKED="$dir/asked" SERVE="$SERVE" FLEET_PINS_CURL="$dir/bin/curl" PATH="$PATH" bash "$script" "$@" > "$dir/out" 2> "$dir/err" ) || status=$?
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
( cd "$dir/pkg-root" && env ASKED="$dir/asked" SERVE="$SERVE" FLEET_PINS_CURL="$dir/bin/curl" bash "$script" apply > "$dir/out" 2> "$dir/err" ) || status=$?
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
( cd "$dir" && env GH_TOKEN=tok123 ASKED="$dir/asked" SERVE="$SERVE" FLEET_PINS_CURL="$dir/bin/curl" bash "$script" apply "$dir/pins.env" > "$dir/out" 2> "$dir/err" ) || status=$?
[ "$status" = 0 ] || fail "token: exit $status"
has "$dir/asked" "Bearer tok123"
[ "$(grep -c 'Bearer' "$dir/asked")" = 1 ] || fail "the token went to more than one address"
grep -F 'Bearer' "$dir/asked" | grep -F 'api.github.com' > /dev/null || fail "the token went to an address that is not api.github.com"
ok "GH_TOKEN is sent to api.github.com only"

# --- usage --------------------------------------------------------------------------------

run bogus "$dir/pins.env"
[ "$status" = 2 ] || fail "an unknown mode exited $status, expected 2"
run apply "$dir/no-such-file"
[ "$status" = 2 ] || fail "a missing file exited $status, expected 2"
ok "an unknown mode or a missing file exits 2"
