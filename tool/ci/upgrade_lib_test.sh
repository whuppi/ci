#!/usr/bin/env bash
# Proves tool/ci/upgrade_lib.sh offline: set_kv for each key shape it accepts
# (a version, a sha256 with and without a platform suffix, a commit id) and each
# refusal (a malformed value, an unknown key, a value with a pipe, an ampersand
# or a backslash), the file left whole when the write fails and when a value is
# refused, the lines around the key untouched; version_lt on equal, shorter,
# longer, numeric and suffixed versions; newer_than_pin on a lower, a higher,
# a v-tagged and a dated answer; sums_digest on a name with spaces, a
# missing name and a repeated name; _fetch's flags and gh_latest_tag's call
# through stub programs. No network.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=/dev/null
source "$here/upgrade_lib.sh"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

sha_a=$(printf 'a%.0s' $(seq 1 64))
sha_b=$(printf 'b%.0s' $(seq 1 64))
ref_a=$(printf 'c%.0s' $(seq 1 40))

fresh() {  # a versions file with every key shape, comments and a similar key
  cat > "$dir/pins.env" <<EOF
# a comment that stays
TOOL_VERSION="1.0.0"
TOOL_VERSION_NOTE="keep"
TOOL_SHA256="$sha_a"
TOOL_SHA256_LINUX_X64="$sha_a"
DOCS_REF="$(printf '0%.0s' $(seq 1 40))"
OTHER="x"
EOF
  cp "$dir/pins.env" "$dir/before"
}

line_of() { grep "^$1=" "$dir/pins.env" | sed -n 1p; }

# --- set_kv: each accepted shape ----------------------------------------

fresh
set_kv TOOL_VERSION "2.3.4-rc.1+b5" "$dir/pins.env"
[ "$(line_of TOOL_VERSION)" = 'TOOL_VERSION="2.3.4-rc.1+b5"' ] || fail "version not written: $(line_of TOOL_VERSION)"
[ "$(line_of TOOL_VERSION_NOTE)" = 'TOOL_VERSION_NOTE="keep"' ] || fail "a key sharing the prefix was touched"
ok "set_kv writes a version and leaves a key that shares its prefix"

set_kv TOOL_SHA256 "$sha_b" "$dir/pins.env"
[ "$(line_of TOOL_SHA256)" = "TOOL_SHA256=\"$sha_b\"" ] || fail "sha256 not written"
set_kv TOOL_SHA256_LINUX_X64 "$sha_b" "$dir/pins.env"
[ "$(line_of TOOL_SHA256_LINUX_X64)" = "TOOL_SHA256_LINUX_X64=\"$sha_b\"" ] || fail "platform sha256 not written"
ok "set_kv writes a sha256, with and without a platform suffix"

set_kv DOCS_REF "$ref_a" "$dir/pins.env"
[ "$(line_of DOCS_REF)" = "DOCS_REF=\"$ref_a\"" ] || fail "commit id not written"
ok "set_kv writes a commit id for a key that ends in _REF"

grep -q '^# a comment that stays$' "$dir/pins.env" || fail "the comment line was lost"
[ "$(line_of OTHER)" = 'OTHER="x"' ] || fail "an unrelated key changed"
[ "$(wc -l < "$dir/pins.env" | tr -d ' ')" = "$(wc -l < "$dir/before" | tr -d ' ')" ] || fail "the line count changed"
ok "set_kv leaves comments, unrelated keys and the line count alone"

# --- set_kv: each refusal leaves the file whole -------------------------

refuse() {  # key value
  fresh
  if set_kv "$1" "$2" "$dir/pins.env" 2> "$dir/err"; then fail "set_kv accepted $1='$2'"; fi
  cmp -s "$dir/before" "$dir/pins.env" || fail "the file changed after refusing $1='$2'"
  [ -s "$dir/err" ] || fail "no message for $1='$2'"
}

refuse TOOL_VERSION "1.0 && touch $dir/pwned"
[ ! -e "$dir/pwned" ] || fail "a refused value ran"
refuse TOOL_VERSION ""
refuse TOOL_SHA256 "abc"
refuse TOOL_SHA256 "$(printf 'A%.0s' $(seq 1 64))"
refuse DOCS_REF "${ref_a%c}"
refuse DOCS_REF "${ref_a}c"
refuse DOCS_REF "$(printf 'g%.0s' $(seq 1 40))"
refuse UNKNOWN_KEY "1.0.0"
refuse TOOL_URL "https://example.com/x"
ok "set_kv refuses a malformed version, sha256 or commit id and an unknown key, and leaves the file whole"

refuse TOOL_VERSION "1|2"
refuse TOOL_VERSION "1&2"
refuse TOOL_VERSION '1\2'
ok "a value with a pipe, an ampersand or a backslash is refused, never written"

# --- set_kv: a failed write leaves the file whole ------------------------

fresh
printf '#!/bin/sh\nexit 1\n' > "$dir/bin/awk"
chmod +x "$dir/bin/awk"
if PATH="$dir/bin:$PATH" set_kv TOOL_VERSION "9.9.9" "$dir/pins.env" 2> /dev/null; then fail "set_kv reported success after a failed write"; fi
cmp -s "$dir/before" "$dir/pins.env" || fail "the file changed after a failed write"
[ ! -e "$dir/pins.env.tmp" ] || fail "a temporary file was left behind"
rm -f "$dir/bin/awk"
ok "a failed write returns 1, leaves the file whole and leaves no temporary file"

# --- version_lt -----------------------------------------------------------

lt() { version_lt "$1" "$2" || fail "version_lt $1 $2 should be true"; }
nlt() { if version_lt "$1" "$2"; then fail "version_lt $1 $2 should be false"; fi; }
lt 1.2.3 1.2.4
lt 1.9.0 1.10.0
lt 1.2 1.2.1
lt 0.9.9 1.0.0
lt 1.0.0-dev 1.0.1
nlt 1.2.3 1.2.3
nlt 1.2.4 1.2.3
nlt 1.10.0 1.9.0
nlt 1.2.1 1.2
nlt 2.0 2.0.0
ok "version_lt compares per numeric field, treats a missing field as zero, and is false for equal"

# --- newer_than_pin -------------------------------------------------------

if newer_than_pin tool 1.2.3 1.2.2 > "$dir/np"; then fail "newer_than_pin accepted a lower answer"; fi
[ "$(cat "$dir/np")" = "tool: pinned 1.2.3, upstream answers 1.2.2, which is lower: the pin is left" ] || fail "newer_than_pin line: $(cat "$dir/np")"
newer_than_pin tool 1.2.3 1.2.4 > /dev/null || fail "newer_than_pin refused a higher answer"
newer_than_pin tool v0.6.0 v1.0.0 > /dev/null || fail "newer_than_pin read a v tag's major as zero"
if newer_than_pin tool v0.6.0 v0.5.0 > /dev/null; then fail "newer_than_pin accepted a lower v tag"; fi
newer_than_pin cloudflared 2026.12.2 2026.12.10 > /dev/null || fail "newer_than_pin read a dated tag as text"
newer_than_pin cloudflared 2026.12.2 2027.1.0 > /dev/null || fail "newer_than_pin refused the next year"
if newer_than_pin cloudflared 2026.12.2 2026.9.1 > /dev/null; then fail "newer_than_pin accepted an earlier month"; fi
ok "newer_than_pin prints one line and refuses a lower answer, takes a higher one, and compares a v tag and a dated tag by their numbers"

# --- sums_digest ------------------------------------------------------------

sums="1111  linux-x86_64/en-US/firefox-1.tar.xz
2222  mac/en-US/Firefox 1.dmg
3333  mac/en-US/Firefox 1.dmg"
[ "$(sums_digest "$sums" "linux-x86_64/en-US/firefox-1.tar.xz")" = 1111 ] || fail "sums_digest: plain name"
[ "$(sums_digest "$sums" "mac/en-US/Firefox 1.dmg")" = 2222 ] || fail "sums_digest: name with a space, first match"
[ -z "$(sums_digest "$sums" "mac/en-US/Firefox")" ] || fail "sums_digest: a prefix matched"
[ -z "$(sums_digest "" "anything")" ] || fail "sums_digest: empty text"
ok "sums_digest takes the digest of the exact name, the first of a repeated name, and nothing for a missing one"

# --- _fetch and gh_latest_tag through stubs -------------------------------

cat > "$dir/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$CALL_LOG"
STUB
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$CALL_LOG"
case "$*" in *good/repo*) echo "v1.2.3" ;; *) exit 1 ;; esac
STUB
chmod +x "$dir/bin/curl" "$dir/bin/gh"

CALL_LOG="$dir/call" PATH="$dir/bin:$PATH" _fetch "https://example.invalid/x" -o "$dir/out"
call=$(cat "$dir/call")
case "$call" in
  "-fsSL --retry 3 --retry-delay 2 --max-redirs 5 --connect-timeout 10 --max-time 30 https://example.invalid/x -o $dir/out") ;;
  *) fail "_fetch called curl with: $call" ;;
esac
ok "_fetch runs curl fail-closed with capped redirects, retries and timeouts, then the caller's arguments"

[ "$(CALL_LOG="$dir/call" PATH="$dir/bin:$PATH" gh_latest_tag good/repo)" = "v1.2.3" ] || fail "gh_latest_tag did not return the tag"
[ "$(cat "$dir/call")" = "api repos/good/repo/releases/latest --jq .tag_name" ] || fail "gh_latest_tag asked: $(cat "$dir/call")"
[ -z "$(CALL_LOG="$dir/call" PATH="$dir/bin:$PATH" gh_latest_tag bad/repo)" ] || fail "gh_latest_tag printed after a failed call"
ok "gh_latest_tag returns the tag verbatim and nothing when gh fails"
echo "upgrade_lib_test: all cases pass"
