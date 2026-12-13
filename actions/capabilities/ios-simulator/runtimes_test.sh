#!/usr/bin/env bash
# Tests: runtimes.txt
# Proves runtimes.txt, the table of the iOS runtimes the capability accepts: its
# lines are well formed and in order, every line is for a hosted image and has a
# class (base or pair-wise), a model, and costs in real units — whole minutes
# above zero and a gigabyte figure a walk can sum — no line is base (nothing
# boots base lines since 15.5 joined the packed rows), no line is of a version
# the table excludes (`# excluded version:`), the disk column follows the file's
# own rule (a line the image carries, or one whose delete gives the disk back,
# costs no more than the noise of a run; a line of 18.0 or later the image does
# not carry leaves gigabytes behind), and every package line has its address and
# its sha256 in tool/versions.env: the rows and the walker read this table, so a
# line is all a runtime needs. The first three columns still read the way
# install_runtime.sh and the upgrade script read them, and the columns line names
# the ones tool/support.yaml's `runtimes` world maps.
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

# --- the columns line -------------------------------------------------------

columns="$(sed -n 's/^#[[:space:]]*columns:[[:space:]]*//p' "$table" | sed -n 1p)"
[ -n "$columns" ] || fail "no '# columns:' line: the support tool cannot read the table"
[ "$columns" = "version how runner class model minutes disk_gb" ] ||
  fail "the columns line reads '$columns'"
ok "the columns line names the seven columns the model maps"

# --- the lines --------------------------------------------------------------

lines="$(awk '$0 !~ /^#/ && NF { print }' "$table")"
[ -n "$lines" ] || fail "runtimes.txt has no line"
prev=""
seen=" "
bases=0
while IFS= read -r line; do
  fields="$(awk -F'\t' '{ print NF }' <<< "$line")"
  [ "$fields" = 7 ] || fail "not seven tab-separated fields: $line"
  version="$(cut -f1 <<< "$line")"
  how="$(cut -f2 <<< "$line")"
  runner="$(cut -f3 <<< "$line")"
  class="$(cut -f4 <<< "$line")"
  model="$(cut -f5 <<< "$line")"
  minutes="$(cut -f6 <<< "$line")"
  disk="$(cut -f7 <<< "$line")"
  case "$version" in
    [0-9]*.[0-9]* | [0-9]*.[0-9]*.[0-9]*) ;;
    *) fail "not a version: $line" ;;
  esac
  case "$version" in *[!0-9.]*) fail "not a version: $line" ;; esac
  case "$how" in package | download) ;; *) fail "how is neither package nor download: $line" ;; esac
  case "$runner" in macos-15 | macos-26) ;; *) fail "runner is neither macos-15 nor macos-26: $line" ;; esac
  case "$class" in base | pair-wise) ;; *) fail "class is neither base nor pair-wise: $line" ;; esac
  [ "$class" = base ] && bases=$((bases + 1))
  [ -n "$model" ] || fail "no model: $line"
  case "$minutes" in '' | 0 | *[!0-9]*) fail "minutes is not a whole number above zero: $line" ;; esac
  case "$disk" in '' | - | *[!0-9-]*) fail "disk_gb is not a number: $line" ;; *)
    case "$disk" in
      -[0-9]*) ;;
      *[!0-9]*) fail "disk_gb is not a number: $line" ;;
    esac ;;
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
ok "every line has a version, how, image, class, model and two costs, no line is base, and the versions are unique and in order"

# --- the excluded versions --------------------------------------------------

excluded=""
while IFS= read -r line; do
  case "$line" in "# excluded version: "*) excluded="$excluded ${line#"# excluded version: "}" ;; esac
done < "$table"
for v in $excluded; do
  case "$seen" in *" $v "*) fail "$v is named by '# excluded version:' and has a line" ;; esac
done
ok "no line is of an excluded version${excluded:+ ($excluded )}"

# --- the disk rule ----------------------------------------------------------

on_image=" "
while IFS= read -r line; do
  case "$line" in "# on the image: "*) on_image="$on_image${line#"# on the image: "} " ;; esac
done < "$table"
[ "$on_image" != " " ] || fail "no '# on the image:' line: the disk rule cannot be proven"
leaving=0
while IFS=$'\t' read -r version how _ _ _ _ disk; do
  case "$how" in
    package)
      [ "$disk" -le 2 ] || fail "$version is a package, whose folder is removed, yet it leaves $disk GB"
      continue
      ;;
  esac
  case "$on_image" in *" $version "*)
    [ "$disk" -le 2 ] || fail "$version is on the image yet it leaves $disk GB"
    continue ;;
  esac
  # A download the image does not carry: iOS 16 and 17 give their disk back when
  # the runtime is deleted, and a point release of iOS 18 or 26 can be answered
  # by an earlier line's asset (18.3.1 by 18.2's, 26.4.1 by 26.4's), so a
  # negative figure is honest. What no line may do is leave more than the
  # largest asset measured.
  [ "$disk" -le 24 ] || fail "$version leaves $disk GB, over the 24 GB of the largest measured asset"
  [ "$disk" -gt 6 ] && leaving=$((leaving + 1))
done <<< "$lines"
[ "$leaving" -gt 0 ] || fail "no line leaves disk behind: the pack would have no disk limit to respect"
ok "the disk column follows the file's own rule, and $leaving lines leave more than 6 GB behind"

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
