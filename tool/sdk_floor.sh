#!/usr/bin/env bash
# shellcheck shell=bash
# ────────────────────────────────────────────────────────────────────
# sdk_floor.sh — find a package's real Dart SDK floor, shared verbatim.
#
# Canonical: whuppi/ci/tool/sdk_floor.sh; a package's copy is taken from the tag it pins
# verbatim into each consumer's tool/. Edit the canonical + re-stamp — never a
# stamped copy. pr-checks fails a consumer PR whose stamped copy drifted.
#
# A pubspec's `environment: sdk:` lower bound is typed by hand and never tested
# downward. This steps down through Dart's stable releases (the newest patch of
# each minor, newest first). For each one it works in a throwaway copy of the
# package (tracked files only) whose lower bound is moved to that release,
# runs the command it is given with that SDK first on PATH, and stops at the
# first failure. The last release that passed is the floor; the first failure
# prints the last 40 lines of its output, which name the cause.
#
# Run from a package's root. The start is the minor of the pubspec's lower
# bound (`>=X.Y.Z <4.0.0` or `^X.Y.Z`), or --from.
#
# Usage: sdk_floor.sh [--from <x.y>] [--stop-at <x.y>] [--keep] -- <command> [args...]
#   --from <x.y>     first minor to try (default: the pubspec's lower bound)
#   --stop-at <x.y>  last minor to try (default 3.0)
#   --keep           keep the temp folders, and print where they are
# The command runs with DART=<sdk>/bin/dart set and <sdk>/bin first on PATH.
# When its first word is `make`, DART=<sdk>/bin/dart is also appended as the
# last argument, so a Makefile with `DART ?= fvm dart` uses the SDK under test.
#
# Release list: the storage listing of Dart's own archive,
#   https://www.googleapis.com/storage/v1/b/dart-archive/o?delimiter=/&prefix=channels/stable/release/
# Each SDK: .../release/<version>/sdk/dartsdk-<os>-<arch>-release.zip, with the
# .sha256sum beside it; a zip whose sha256 differs is refused.
#
# Output: one line per SDK, `<version>: pass` or `<version>: FAIL (exit N)`,
# then `floor: <version>` and `first failure: <version>`, or `floor: at or
# below <stop-at>` when none failed. Exit 0 when it reached an answer, 2 for
# a usage error, 1 when a download or the setup failed.
#
# Env:
#   SDK_FLOOR_CACHE     where unpacked SDKs are kept (default ~/.cache/sdk-floor);
#                       a version already there is not downloaded again
#   SDK_FLOOR_FETCH     program that fetches, called as `<program> <url> <file>`
#                       (default curl); a test serves the files from a folder
#   SDK_FLOOR_RELEASES  file with one release version per line, used instead of
#                       the archive's listing
#   SDK_FLOOR_UNAME     program used instead of `uname`, for the os and cpu
# ────────────────────────────────────────────────────────────────────
set -euo pipefail

usage() {
  echo "usage: sdk_floor.sh [--from <x.y>] [--stop-at <x.y>] [--keep] -- <command> [args...]" >&2
}

from=""
stop_at="3.0"
keep=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --from | --stop-at)
      [ "$#" -ge 2 ] || { echo "sdk_floor: $1 needs a value" >&2; usage; exit 2; }
      case "$2" in
        [0-9]*.[0-9]*) ;;
        *) echo "sdk_floor: $1 wants <x.y>, got: $2" >&2; exit 2 ;;
      esac
      case "$2" in
        *[!0-9.]* | *.*.*) echo "sdk_floor: $1 wants <x.y>, got: $2" >&2; exit 2 ;;
      esac
      if [ "$1" = --from ]; then from="$2"; else stop_at="$2"; fi
      shift 2
      ;;
    --keep) keep=1; shift ;;
    --) shift; break ;;
    *) echo "sdk_floor: unknown argument: $1" >&2; usage; exit 2 ;;
  esac
done
if [ "$#" -lt 1 ]; then
  echo "sdk_floor: no command after --" >&2
  usage
  exit 2
fi
cmd=("$@")

uname_cmd="${SDK_FLOOR_UNAME:-uname}"
case "$("$uname_cmd" -s)" in
  Darwin) os=macos ;;
  Linux) os=linux ;;
  *) echo "sdk_floor: only macOS and Linux are supported, not $("$uname_cmd" -s)" >&2; exit 2 ;;
esac
case "$("$uname_cmd" -m)" in
  arm64 | aarch64) arch=arm64 ;;
  x86_64 | amd64) arch=x64 ;;
  *) echo "sdk_floor: unsupported cpu: $("$uname_cmd" -m)" >&2; exit 2 ;;
esac

[ -f pubspec.yaml ] || { echo "sdk_floor: no pubspec.yaml here; run it from a package's root" >&2; exit 2; }

# The sdk line inside the environment: block.
sdk_line=$(awk '/^environment:/{e=1; next} /^[^ \t#]/{e=0} e && /^[ \t]+sdk:/{print; exit}' pubspec.yaml)
bound=$(printf '%s\n' "$sdk_line" | sed -nE "s/^[[:space:]]+sdk:[[:space:]]*[\"']?(>=|\\^)[[:space:]]*([0-9]+\\.[0-9]+\\.[0-9]+).*/\\2/p")
if [ -z "$bound" ]; then
  echo "sdk_floor: pubspec.yaml has no sdk lower bound (wanted sdk: \">=X.Y.Z <4.0.0\" or sdk: ^X.Y.Z under environment:)" >&2
  exit 2
fi
[ -n "$from" ] || from="${bound%.*}"

cache="${SDK_FLOOR_CACHE:-$HOME/.cache/sdk-floor}"
work=$(mktemp -d "${TMPDIR:-/tmp}/sdk-floor.XXXXXX")
cleanup() {
  if [ "$keep" = 1 ]; then
    echo "kept: $work"
  else
    rm -rf "$work"
  fi
}
trap cleanup EXIT

fetch() { # fetch <url> <file>
  if [ -n "${SDK_FLOOR_FETCH:-}" ]; then
    "$SDK_FLOOR_FETCH" "$1" "$2"
  else
    curl -fsSL --retry 3 --connect-timeout 10 --max-time 1800 -o "$2" "$1"
  fi
}

sha256_of() { # sha256_of <file>
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum < "$1" | awk '{print $1}'
  else
    shasum -a 256 < "$1" | awk '{print $1}'
  fi
}

# The release list, newest patch of every minor, newest first, from --from down to --stop-at.
if [ -n "${SDK_FLOOR_RELEASES:-}" ]; then
  cp "$SDK_FLOOR_RELEASES" "$work/all.txt"
else
  listing="https://www.googleapis.com/storage/v1/b/dart-archive/o?delimiter=/&prefix=channels/stable/release/"
  fetch "$listing" "$work/listing.json" || { echo "sdk_floor: could not fetch the release list: $listing" >&2; exit 1; }
  grep -oE 'release/[0-9]+\.[0-9]+\.[0-9]+/' "$work/listing.json" | sed -E 's#release/##; s#/$##' > "$work/all.txt" || true
fi
sort -t. -k1,1nr -k2,2nr -k3,3nr "$work/all.txt" \
  | awk -F. -v hi="$from" -v lo="$stop_at" '
      BEGIN { split(hi, h, "."); split(lo, l, "."); top = h[1] * 1000 + h[2]; bottom = l[1] * 1000 + l[2] }
      { key = $1 * 1000 + $2 }
      key <= top && key >= bottom && !seen[$1 "." $2]++ { print }
    ' > "$work/versions.txt"
if [ ! -s "$work/versions.txt" ]; then
  echo "sdk_floor: no stable release between $stop_at and $from" >&2
  exit 1
fi

# install_sdk <version>: leaves the SDK at $cache/<version>/dart-sdk, verified.
install_sdk() {
  local v="$1" base part zip sum want got
  [ -x "$cache/$v/dart-sdk/bin/dart" ] && return 0
  base="https://storage.googleapis.com/dart-archive/channels/stable/release/$v/sdk/dartsdk-$os-$arch-release.zip"
  mkdir -p "$cache"
  part=$(mktemp -d "$cache/.part.XXXXXX")
  zip="$part/sdk.zip"
  sum="$part/sdk.zip.sha256sum"
  fetch "$base" "$zip" || { rm -rf "$part"; echo "sdk_floor: download failed: $base" >&2; return 1; }
  fetch "$base.sha256sum" "$sum" || { rm -rf "$part"; echo "sdk_floor: download failed: $base.sha256sum" >&2; return 1; }
  want=$(awk '{print tolower($1); exit}' "$sum")
  got=$(sha256_of "$zip")
  case "$want" in
    *[!0-9a-f]* | '') rm -rf "$part"; echo "sdk_floor: $v: the .sha256sum file holds no sha256" >&2; return 1 ;;
  esac
  if [ "${#want}" != 64 ] || [ "$want" != "$got" ]; then
    rm -rf "$part"
    echo "sdk_floor: HASH MISMATCH for $v: expected $want, got $got; refusing it" >&2
    return 1
  fi
  mkdir "$part/x"
  command -v unzip >/dev/null 2>&1 || { rm -rf "$part"; echo "sdk_floor: unzip is not installed" >&2; return 1; }
  unzip -q "$zip" -d "$part/x" || { rm -rf "$part"; echo "sdk_floor: could not unpack $v" >&2; return 1; }
  [ -x "$part/x/dart-sdk/bin/dart" ] || { rm -rf "$part"; echo "sdk_floor: $v: the zip has no dart-sdk/bin/dart" >&2; return 1; }
  rm -rf "${cache:?}/$v"
  mv "$part/x" "$cache/$v"
  rm -rf "$part"
}

# make_copy <version> <folder>: the tracked files, with the lower bound moved.
make_copy() {
  local v="$1" copy="$2" f
  mkdir -p "$copy"
  while IFS= read -r -d '' f; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    mkdir -p "$copy/$(dirname "$f")"
    cp -pP "$f" "$copy/$f"
  done < <(git ls-files -z)
  awk -v v="$v" '
    /^environment:/ { e = 1; print; next }
    /^[^ \t#]/ { e = 0 }
    e && !done && /^[ \t]+sdk:/ {
      if (index($0, ">=")) { sub(/>=[ \t]*[0-9]+\.[0-9]+\.[0-9]+/, ">=" v) }
      else { sub(/\^[0-9]+\.[0-9]+\.[0-9]+/, "^" v) }
      done = 1
    }
    { print }
  ' "$copy/pubspec.yaml" > "$copy/pubspec.yaml.new"
  mv "$copy/pubspec.yaml.new" "$copy/pubspec.yaml"
  rm -f "$copy/pubspec.lock"
}

first_fail=""
last_pass=""
n=0
while IFS= read -r v; do
  install_sdk "$v" || exit 1
  sdk="$cache/$v/dart-sdk"
  n=$((n + 1))
  copy="$work/copy-$n"
  make_copy "$v" "$copy"
  run=("${cmd[@]}")
  case "${cmd[0]}" in
    make) run+=("DART=$sdk/bin/dart") ;;
  esac
  rc=0
  (cd "$copy" && PATH="$sdk/bin:$PATH" DART="$sdk/bin/dart" "${run[@]}") > "$work/out-$n.log" 2>&1 || rc=$?
  if [ "$rc" = 0 ]; then
    echo "$v: pass"
    last_pass="$v"
  else
    echo "$v: FAIL (exit $rc)"
    tail -n 40 "$work/out-$n.log"
    first_fail="$v"
    break
  fi
done < "$work/versions.txt"

if [ -n "$first_fail" ]; then
  echo "floor: ${last_pass:-none (the newest release already fails)}"
  echo "first failure: $first_fail"
else
  echo "floor: at or below $stop_at"
fi
