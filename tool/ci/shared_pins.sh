#!/usr/bin/env bash
# The shared pins: finds the newest value of each pin group a package's
# versions file holds, and in `apply` writes it. The groups, each moved only
# when its key is already in the file:
#
#   pana               PANA_VERSION           pub.dev, .latest.version
#   mdn-bcd            MDN_BCD_VERSION        the npm registry's latest of
#                      MDN_BCD_SHA256         @mdn/browser-compat-data; the sha256
#                                             is the tarball's, taken only after
#                                             the tarball matches the registry's
#                                             own dist.integrity (sha512)
#   flutter-platforms  FLUTTER_PLATFORMS_REF  the newest commit of flutter/website
#                      FLUTTER_PLATFORMS_SHA256 that touches supported-platforms.md;
#                                             the sha256 is the raw file's at it
#
# A version is written only when it is newer by version_lt (never a downgrade),
# every write goes through set_kv, and a group is written whole or not at all.
# Each move prints `<name>: <old> -> <new>`.
#
# An upstream that does not answer, or answers with nothing usable, prints a
# warning and leaves its group alone; the exit status stays 0. A value set_kv
# refuses and a tarball that does not match its integrity are refused: the group
# is left as it was, the other groups still run, and the exit status is 1.
#
# The floor builds a package supports are never moved: `check` and `apply`
# leave every *_FLOOR_* key alone. `floors` only asks that each one can still
# be downloaded:
#
#   floors             CHROME_FLOOR_VERSION    chrome and chromedriver, for each
#                      FIREFOX_FLOOR_VERSION   platform whose hash key the file
#                      GECKODRIVER_FLOOR_VERSION holds (CHROME_FLOOR_SHA256_<P>,
#                                              CHROMEDRIVER_FLOOR_SHA256_<P>,
#                                              FIREFOX_FLOOR_SHA256_<P>,
#                                              GECKODRIVER_FLOOR_SHA256_<P>)
#
# It sends one HEAD request per asset to the address the capability downloads
# (tool/ci/browser_urls.sh), downloads nothing and writes nothing, and prints
# `<name> <platform> ok (<code>)` or `<name> <platform> gone upstream (<code>)`.
# A 404 or 410 is gone and the exit status is 1; any other answer that is not a
# success (a timeout, a server error) prints a warning, since the build is not
# known to be gone, and the exit status stays 0.
#
# Overrides for the offline test (shared_pins_test.sh), each with today's value as
# the default:
#   SHARED_PINS_CURL   the program that fetches an address (default curl); it is
#                     called as curl is: options, then the address, and it
#                     writes the answer to stdout or to the file after -o; in
#                     `floors` it is called with -w '%{http_code}' and prints
#                     the status code of the address
#   GH_TOKEN          when set, sent as a bearer token to api.github.com only,
#                     to lift the rate limit of the commits request
#
# Usage: tool/ci/shared_pins.sh <check|apply|floors> [versions file]
#   check   prints the moves, writes nothing
#   apply   prints the moves and writes them
#   floors  asks that each floor build can still be downloaded
#   the file defaults to tool/versions.env under the current folder
#
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=/dev/null
source "$here/lib.sh"
# shellcheck source=/dev/null
source "$here/upgrade_lib.sh"
# shellcheck source=/dev/null
source "$here/browser_urls.sh"

mode="${1:-}"
case "$mode" in
  check|apply|floors) ;;
  *) echo "usage: tool/ci/shared_pins.sh <check|apply|floors> [versions file]" >&2; exit 2 ;;
esac
file="${2:-tool/versions.env}"
[ -f "$file" ] || { echo "shared_pins: no such file: $file" >&2; exit 2; }

refused=0

has_key() { grep -q "^$1=" "$file"; }

get_kv() {  # KEY -> the quoted value the file holds
  sed -n "s/^$1=\"\(.*\)\"\$/\1/p" "$file" | sed -n 1p
}

warn() { echo "::warning::shared_pins: $1" >&2; }
refuse() { echo "::error::shared_pins: $1" >&2; refused=1; }

# ── floor builds ─────────────────────────────────────────────────────
# Asks, for every floor asset the file holds a hash for, that its address
# still answers. Reads and writes nothing else, and ends the script.
if [ "$mode" = floors ]; then
  # asset NAME PLATFORM ADDRESS: one HEAD request through the override; the status
  # code is read from curl's own output.
  asset() {
    local name="$1" platform="$2" url="$3" code
    code="$("${SHARED_PINS_CURL:-curl}" -sSIL -o /dev/null -w '%{http_code}' --retry 3 --retry-delay 2 --max-redirs 5 --connect-timeout 10 --max-time 60 "$url" 2>/dev/null || true)"
    case "$code" in
      2??) echo "$name $platform ok ($code)" ;;
      404|410) echo "$name $platform gone upstream ($code)"; refuse "$name $platform gone upstream ($code): $url" ;;
      *) echo "$name $platform not checked (${code:-no answer})"; warn "$name $platform: $url answered ${code:-nothing}, not known to be gone" ;;
    esac
  }
  # One asset per platform whose hash key the file holds, at the address the
  # capability downloads.
  chrome_floor="$(get_kv CHROME_FLOOR_VERSION)"
  # A floor from the Chromium snapshots (CHROME_FLOOR_POSITION) is asked at
  # the snapshot address, on Linux only, as the capability installs it.
  chrome_position="$(get_kv CHROME_FLOOR_POSITION)"
  firefox_floor="$(get_kv FIREFOX_FLOOR_VERSION)"
  gecko_floor="$(get_kv GECKODRIVER_FLOOR_VERSION)"
  for platform in LINUX_X64 MACOS_ARM64 WINDOWS_X64; do
    if [ -n "$chrome_floor" ] && has_key "CHROME_FLOOR_SHA256_$platform"; then
      asset chrome "$platform" "$(chrome_url "$chrome_floor" "$platform" chrome "$chrome_position")"
    fi
    if [ -n "$chrome_floor" ] && has_key "CHROMEDRIVER_FLOOR_SHA256_$platform"; then
      asset chromedriver "$platform" "$(chrome_url "$chrome_floor" "$platform" driver "$chrome_position")"
    fi
    if [ -n "$gecko_floor" ] && has_key "GECKODRIVER_FLOOR_SHA256_$platform"; then
      asset geckodriver "$platform" "$(geckodriver_url "$gecko_floor" "$platform")"
    fi
  done
  for platform in LINUX_X64 MACOS WINDOWS_X64; do
    if [ -n "$firefox_floor" ] && has_key "FIREFOX_FLOOR_SHA256_$platform"; then
      asset firefox "$platform" "$(firefox_url "$firefox_floor" "$platform")"
    fi
  done
  exit "$refused"
fi

ensure_jq

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Hardened GET like _fetch of the upgrade library, through the override; the longer limit is
# for the tarball.
pins_get() { "${SHARED_PINS_CURL:-curl}" -fsSL --retry 3 --retry-delay 2 --max-redirs 5 --connect-timeout 10 --max-time 120 "$@"; }

# name old new KEY value [KEY value]...: writes the pairs to a copy, and only
# when every one passes set_kv does apply move the copy over the file. A key
# the file lacks is skipped.
move() {
  local name="$1" old="$2" new="$3" copy="$work/copy" key
  shift 3
  cp "$file" "$copy"
  while [ "$#" -ge 2 ]; do
    key="$1"
    if has_key "$key"; then
      set_kv "$key" "$2" "$copy" || { refuse "$name: $key was refused, the group is left as it was"; return 0; }
    fi
    shift 2
  done
  [ "$mode" = apply ] && mv "$copy" "$file"
  echo "$name: $old -> $new"
}

# ── pana ──────────────────────────────────────────────────────────────
if has_key PANA_VERSION; then
  old="$(get_kv PANA_VERSION)"
  new="$(pins_get https://pub.dev/api/packages/pana 2>/dev/null | jq -r '.latest.version // empty' 2>/dev/null || true)"
  if [ -z "$new" ]; then
    warn "pana: pub.dev did not answer, left alone"
  elif version_lt "$old" "$new"; then
    move pana "$old" "$new" PANA_VERSION "$new"
  fi
fi

# ── @mdn/browser-compat-data ───────────────────────────────────────────
if has_key MDN_BCD_VERSION; then
  old="$(get_kv MDN_BCD_VERSION)"
  meta="$(pins_get https://registry.npmjs.org/@mdn/browser-compat-data/latest 2>/dev/null || true)"
  new="$(jq -r '.version // empty' <<< "$meta" 2>/dev/null || true)"
  integrity="$(jq -r '.dist.integrity // empty' <<< "$meta" 2>/dev/null || true)"
  if [ -z "$new" ]; then
    warn "mdn-bcd: the npm registry did not answer, left alone"
  elif version_lt "$old" "$new"; then
    if ! grep -E '^[A-Za-z0-9._+-]+$' > /dev/null <<< "$new"; then
      refuse "mdn-bcd: malformed version from the registry: '$new'"
    elif ! pins_get -o "$work/bcd.tgz" "https://registry.npmjs.org/@mdn/browser-compat-data/-/browser-compat-data-$new.tgz" 2>/dev/null \
         || [ ! -s "$work/bcd.tgz" ]; then
      warn "mdn-bcd: the tarball of $new did not download, left alone"
    else
      got="sha512-$(openssl dgst -sha512 -binary < "$work/bcd.tgz" | openssl base64 -A)"
      if [ "$got" != "$integrity" ]; then
        refuse "mdn-bcd: the tarball of $new does not match the registry's integrity ($integrity), left alone"
      else
        move mdn-bcd "$old" "$new" MDN_BCD_VERSION "$new" MDN_BCD_SHA256 "$(sha256_file "$work/bcd.tgz")"
      fi
    fi
  fi
fi

# ── flutter/website supported-platforms.md ─────────────────────────────
if has_key FLUTTER_PLATFORMS_REF; then
  old="$(get_kv FLUTTER_PLATFORMS_REF)"
  commits_url="https://api.github.com/repos/flutter/website/commits?path=sites/docs/src/content/reference/supported-platforms.md&per_page=1"
  if [ -n "${GH_TOKEN:-}" ]; then
    commits="$(pins_get -H "Authorization: Bearer $GH_TOKEN" "$commits_url" 2>/dev/null || true)"
  else
    commits="$(pins_get "$commits_url" 2>/dev/null || true)"
  fi
  new="$(jq -r '.[0].sha // empty' <<< "$commits" 2>/dev/null || true)"
  if [ -z "$new" ]; then
    warn "flutter-platforms: GitHub did not answer, left alone"
  elif [ "$new" != "$old" ]; then
    if ! grep -E '^[0-9a-f]{40}$' > /dev/null <<< "$new"; then
      refuse "flutter-platforms: malformed commit id from GitHub: '$new'"
    elif ! pins_get -o "$work/platforms.md" "https://raw.githubusercontent.com/flutter/website/$new/sites/docs/src/content/reference/supported-platforms.md" 2>/dev/null \
         || [ ! -s "$work/platforms.md" ]; then
      warn "flutter-platforms: the file at $new did not download, left alone"
    else
      move flutter-platforms "$old" "$new" FLUTTER_PLATFORMS_REF "$new" FLUTTER_PLATFORMS_SHA256 "$(sha256_file "$work/platforms.md")"
    fi
  fi
fi

exit "$refused"
