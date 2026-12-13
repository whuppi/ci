#!/usr/bin/env bash
# Tests: runtimes.txt
# Proves runtimes.txt, the table of the iOS runtimes the capability accepts:
# its lines are well formed and in order, every line is for macos-15 and has a
# class (base or pair-wise), a model and a major, no line is base (nothing
# boots base lines since 15.5 joined the pile rows, and the row of the newest
# runtime names its version by the machine, not by a line), every major's
# lines are adjacent in the table (one pile is one row and walks its versions
# in order), every line's major is its version's first number, no line is of a
# version the table excludes (`# excluded version:`), and every package line
# has its address and its sha256 in tool/versions.env: the jobs read the
# table, so a line is all a runtime needs. The first two columns still read
# the way install_runtime.sh and the upgrade script read them.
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
bases=0
while IFS= read -r line; do
  fields="$(awk -F'\t' '{ print NF }' <<< "$line")"
  [ "$fields" = 6 ] || fail "not six tab-separated fields: $line"
  version="$(cut -f1 <<< "$line")"
  how="$(cut -f2 <<< "$line")"
  runner="$(cut -f3 <<< "$line")"
  class="$(cut -f4 <<< "$line")"
  model="$(cut -f5 <<< "$line")"
  major="$(cut -f6 <<< "$line")"
  case "$version" in
    [0-9]*.[0-9]* | [0-9]*.[0-9]*.[0-9]*) ;;
    *) fail "not a version: $line" ;;
  esac
  case "$version" in *[!0-9.]*) fail "not a version: $line" ;; esac
  case "$how" in package | download) ;; *) fail "how is neither package nor download: $line" ;; esac
  [ "$runner" = macos-15 ] || fail "runner is not macos-15: $line"
  case "$class" in base | pair-wise) ;; *) fail "class is neither base nor pair-wise: $line" ;; esac
  [ "$class" = base ] && bases=$((bases + 1))
  [ -n "$model" ] || fail "no model: $line"
  [ "$major" = "${version%%.*}" ] || fail "major is not the version's first number ($major for $version): $line"
  case "$seen" in *" $version "*) fail "version listed twice: $version" ;; esac
  seen="$seen$version "
  if [ -n "$prev" ]; then
    first="$(printf '%s\n%s\n' "$prev" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | sed -n 1p)"
    [ "$first" = "$prev" ] || fail "$version is listed after $prev, the table is in version order"
  fi
  prev="$version"
done <<< "$lines"
[ "$bases" = 0 ] || fail "no line may be class base now that every older runtime walks in a pile, found $bases"
ok "every line has a version, how, macos-15, class, model and major, 15.5 and the rest are pair-wise with no base line, and the versions are unique and in order"

# --- the majors, which are the piles ----------------------------------------

blocks=0
blocks_seen=" "
prev_major=""
while IFS=$'\t' read -r _ _ _ _ _ major; do
  if [ "$major" != "$prev_major" ]; then
    case "$blocks_seen " in *" $major "*) fail "major $major is listed, left, and came back: a pile's lines must be adjacent";; esac
    blocks_seen="$blocks_seen$major "
    prev_major="$major"
    blocks=$((blocks + 1))
  fi
done <<< "$lines"
[ "$blocks" -gt 0 ] || fail "the table names no pile"
ok "one major is one block of adjacent lines, $blocks blocks in all: the piles a scarce runner walks"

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
