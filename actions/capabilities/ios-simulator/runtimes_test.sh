#!/usr/bin/env bash
# Tests: runtimes.txt
# Proves runtimes.txt, the table of the iOS runtimes the capability accepts: its
# lines are well formed and in order, every line is for macos-15 and has a class
# (base or pair-wise), a model and a part, no line is base (nothing boots base
# lines since 15.5 joined the part rows), no line is
# of a version the table excludes (`# excluded version:`), no part holds more
# than two lines that leave disk behind (a `download` line of 18.0 or later that
# the image does not carry, named by `# on the image:`), and every package line
# has its address and its sha256 in tool/versions.env: the jobs read the table,
# so a line is all a runtime needs. The first three columns still read the way
# install_runtime.sh and the upgrade script read them.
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
  part="$(cut -f6 <<< "$line")"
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
  case "$part" in
    '' | *[!0-9]* | 0*) fail "part is not a whole number from 1: $line" ;;
  esac
  case "$seen" in *" $version "*) fail "version listed twice: $version" ;; esac
  seen="$seen$version "
  if [ -n "$prev" ]; then
    first="$(printf '%s\n%s\n' "$prev" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | sed -n 1p)"
    [ "$first" = "$prev" ] || fail "$version is listed after $prev, the table is in version order"
  fi
  prev="$version"
done <<< "$lines"
[ "$bases" = 0 ] || fail "no line may be class base now that check-ios-simulator boots no base runtime, found $bases"
ok "every line has a version, how, macos-15, class, model and part, no line is base, and the versions are unique and in order"

# --- the excluded versions --------------------------------------------------

excluded=""
while IFS= read -r line; do
  case "$line" in "# excluded version: "*) excluded="$excluded ${line#"# excluded version: "}" ;; esac
done < "$table"
for v in $excluded; do
  case "$seen" in *" $v "*) fail "$v is named by '# excluded version:' and has a line" ;; esac
done
ok "no line is of an excluded version${excluded:+ ($excluded )}"

# --- the parts --------------------------------------------------------------

on_image=" "
while IFS= read -r line; do
  case "$line" in "# on the image: "*) on_image="$on_image${line#"# on the image: "} " ;; esac
done < "$table"
[ "$on_image" != " " ] || fail "no '# on the image:' line: the disk rule cannot be proven"
leaving=" "
while IFS=$'\t' read -r version how _ _ _ part; do
  [ "$how" = download ] || continue
  [ "${version%%.*}" -ge 18 ] || continue
  case "$on_image" in *" $version "*) continue ;; esac
  leaving="$leaving$part "
done <<< "$lines"
for p in $leaving; do
  count="$(tr ' ' '\n' <<< "$leaving" | grep -c -x -F -- "$p")"
  [ "$count" -le 2 ] || fail "part $p holds $count lines that leave disk behind, at most two"
done
ok "no part holds more than two lines that leave disk behind"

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
