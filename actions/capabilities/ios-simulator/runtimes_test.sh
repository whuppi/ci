#!/usr/bin/env bash
# Tests: runtimes.txt
# Proves runtimes.txt, the table of the iOS runtimes the capability accepts:
# its lines are well formed and in order, every line has a runner, model, major
# and sdk (the support tool computes every line's class: a walk is pairwise,
# and the first and last version are rows of their own), every major's lines
# are adjacent in the table (one walk is one row and walks its versions in
# order), every line's major is its version's first number, its sdk is the
# runtime's major and at most its version, its runner is the image whose
# simulator SDKs cover that sdk (macos-15 up to 26.2, macos-26 up to 26.5,
# xcode-27 from 27.0), no
# line is of a version the table excludes (`# excluded version:`), and every
# package line has its address and its sha256 in tool/versions.env: the jobs
# read the table, so a line is all a runtime needs. The first two columns still
# read the way install_runtime.sh and the upgrade script read them.
# IOS_SIMULATOR_TABLE names another table to prove (default runtimes.txt).
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
table="${IOS_SIMULATOR_TABLE:-$here/runtimes.txt}"
# shellcheck source=/dev/null
source "$root/tool/versions.env"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the lines --------------------------------------------------------------

lines="$(awk '$0 !~ /^#/ && NF { print }' "$table")"
[ -n "$lines" ] || fail "runtimes.txt has no line"
prev=""
seen=" "
while IFS= read -r line; do
  fields="$(awk -F'\t' '{ print NF }' <<< "$line")"
  [ "$fields" = 10 ] || fail "not ten tab-separated fields: $line"
  version="$(cut -f1 <<< "$line")"
  how="$(cut -f2 <<< "$line")"
  runner="$(cut -f3 <<< "$line")"
  model="$(cut -f4 <<< "$line")"
  major="$(cut -f5 <<< "$line")"
  sdk="$(cut -f6 <<< "$line")"
  class="$(cut -f7 <<< "$line")"
  why="$(cut -f8 <<< "$line")"
  safari="$(cut -f9 <<< "$line")"
  case "$safari" in "" | [0-9]*.[0-9]*) ;; *) fail "safari is neither blank nor a version: $line" ;; esac
  case "$version" in
    [0-9]*.[0-9]* | [0-9]*.[0-9]*.[0-9]*) ;;
    *) fail "not a version: $line" ;;
  esac
  case "$version" in *[!0-9.]*) fail "not a version: $line" ;; esac
  case "$how" in package | download) ;; *) fail "how is neither package nor download: $line" ;; esac
  case "$runner" in macos-15 | macos-26 | xcode-27) ;; *) fail "runner is not macos-15, macos-26 or xcode-27: $line" ;; esac
  [ -n "$model" ] || fail "no model: $line"
  case "$sdk" in [0-9]*.[0-9]*) ;; *) fail "sdk is not a version: $line" ;; esac
  case "$sdk" in *[!0-9.]*) fail "sdk is not a version: $line" ;; esac
  [ "${sdk%%.*}" = "${version%%.*}" ] || fail "sdk $sdk is not the runtime's major ($version): $line"
  awk -v s="$sdk" -v v="$version" 'BEGIN {
    ns = split(s, S, "."); nv = split(v, V, ".")
    for (i = 1; i <= 3; i++) {
      x = (i <= ns ? S[i] : 0) + 0; y = (i <= nv ? V[i] : 0) + 0
      if (x < y) exit 0
      if (x > y) exit 1
    }
    exit 0
  }' || fail "sdk $sdk is above version $version: $line"
  want_runner=macos-15
  # Every iOS 26 runtime is macos-26's: the virtual Mac of macos-15 has no Xcode for one.
  [ "${sdk%%.*}" -lt 26 ] || want_runner=macos-26
  [ "${sdk%%.*}" -lt 27 ] || want_runner=xcode-27
  [ "$runner" = "$want_runner" ] || fail "runner $runner does not match the image that covers sdk $sdk: $line"
  [ "$major" = "${version%%.*}" ] || fail "major is not the version's first number ($major for $version): $line"
  case "$class" in
    "") [ -z "$why" ] || fail "a why with no class: $line" ;;
    base) [ -n "$why" ] || fail "a typed class with no why: $line" ;;
    *) fail "class is not blank or base: $line" ;;
  esac
  case "$seen" in *" $version "*) fail "version listed twice: $version" ;; esac
  seen="$seen$version "
  if [ -n "$prev" ]; then
    first="$(printf '%s\n%s\n' "$prev" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | sed -n 1p)"
    [ "$first" = "$prev" ] || fail "$version is listed after $prev, the table is in version order"
  fi
  prev="$version"
done <<< "$lines"
ok "every line has a version, how, runner, model, major, sdk, class and why, its sdk fits its runtime and its runner, and the versions are unique and in order"

# --- the walks --------------------------------------------------------------

blocks=0
blocks_seen=" "
prev_walk=""
while IFS= read -r line; do
  major="$(cut -f5 <<< "$line")"
  walk="$(cut -f10 <<< "$line")"
  case "$walk" in "$major" | "$major".*) ;; *) fail "the walk '$walk' does not begin with its major $major: $line" ;; esac
  if [ "$walk" != "$prev_walk" ]; then
    case "$blocks_seen " in *" $walk "*) fail "walk $walk is listed, left, and came back: a walk's lines must be adjacent";; esac
    blocks_seen="$blocks_seen$walk "
    prev_walk="$walk"
    blocks=$((blocks + 1))
  fi
done <<< "$lines"
[ "$blocks" -gt 0 ] || fail "the table names no walk"
ok "one walk is one block of adjacent lines within one major, $blocks blocks in all"

# --- the excluded versions --------------------------------------------------

excluded=""
while IFS= read -r line; do
  case "$line" in "# excluded version: "*) excluded="$excluded ${line#"# excluded version: "}" ;; esac
done < "$table"
for v in $excluded; do
  case "$seen" in *" $v "*) fail "$v is named by '# excluded version:' and has a line" ;; esac
done
ok "no line is of an excluded version${excluded:+ ($excluded )}"

# --- the pins ---------------------------------------------------------------

while IFS=$'\t' read -r version how _; do
  [ "$how" = package ] || continue
  key="IOS_RUNTIME_${version//./_}"
  url_var="${key}_URL"
  sha_var="${key}_SHA256"
  [ -n "${!url_var:-}" ] || fail "package $version has no $url_var in tool/versions.env"
  sha="${!sha_var:-}"
  [ "${#sha}" = 64 ] && [ -z "${sha//[0-9a-f]/}" ] || fail "package $version has no sha256 in tool/versions.env"
done <<< "$lines"
ok "every package has its address and its sha256"

echo "runtimes_test: all cases pass"
