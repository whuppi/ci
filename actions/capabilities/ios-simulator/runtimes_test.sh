#!/usr/bin/env bash
# Tests: runtimes.txt
# Proves runtimes.txt, the table of the iOS runtimes the capability accepts: its
# lines are well formed and in order, every package line has its address in
# tool/versions.env and its sha256 (or the comment line "pin pending" for that
# version while the sha256 is not there), and the ios-simulator job of
# self-check.yml has one row for every line that can run, plus `newest`, with
# the line's runner and the class base for 15.5 and newest and pair-wise for the
# rest. IOS_SIMULATOR_WORKFLOW names another workflow file to read the rows from.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
table="$here/runtimes.txt"
workflow="${IOS_SIMULATOR_WORKFLOW:-$root/.github/workflows/self-check.yml}"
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
  [ "$fields" = 3 ] || fail "not three tab-separated fields: $line"
  version="$(cut -f1 <<< "$line")"
  how="$(cut -f2 <<< "$line")"
  runner="$(cut -f3 <<< "$line")"
  case "$version" in
    [0-9]*.[0-9]* | [0-9]*.[0-9]*.[0-9]*) ;;
    *) fail "not a version: $line" ;;
  esac
  case "$version" in *[!0-9.]*) fail "not a version: $line" ;; esac
  case "$how" in package | download) ;; *) fail "how is neither package nor download: $line" ;; esac
  case "$runner" in macos-15 | macos-26) ;; *) fail "runner is neither macos-15 nor macos-26: $line" ;; esac
  case "$seen" in *" $version "*) fail "version listed twice: $version" ;; esac
  seen="$seen$version "
  if [ -n "$prev" ]; then
    first="$(printf '%s\n%s\n' "$prev" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | sed -n 1p)"
    [ "$first" = "$prev" ] || fail "$version is listed after $prev, the table is in version order"
  fi
  prev="$version"
done <<< "$lines"
ok "every line has a version, how and runner, and the versions are unique and in order"

# --- the pins ---------------------------------------------------------------

pending=" "
while IFS= read -r line; do
  case "$line" in "# pin pending: "*) pending="$pending$(cut -d' ' -f4 <<< "$line") " ;; esac
done < "$table"
while IFS=$'\t' read -r version how _; do
  [ "$how" = package ] || continue
  key="IOS_RUNTIME_${version//./_}"
  url_var="${key}_URL"
  sha_var="${key}_SHA256"
  [ -n "${!url_var:-}" ] || fail "package $version has no $url_var in tool/versions.env"
  case "$pending" in
    *" $version "*)
      [ -z "${!sha_var:-}" ] || fail "$version says its pin is pending, and $sha_var is there: remove the comment line"
      ;;
    *)
      sha="${!sha_var:-}"
      [ "${#sha}" = 64 ] && [ -z "${sha//[0-9a-f]/}" ] || fail "package $version has no sha256 and no 'pin pending' comment line"
      ;;
  esac
done <<< "$lines"
for v in $pending; do
  awk -F'\t' -v v="$v" '$0 !~ /^#/ && ($1 "") == v && $2 == "package" { f = 1 } END { exit !f }' "$table" \
    || fail "'pin pending' names $v, which is not a package line"
done
ok "every package has its address, and its sha256 or a pending comment"

# --- the job of self-check.yml ----------------------------------------------

rows="$(awk '/^  ios-simulator:$/ { in_job = 1; next } in_job && /^  [a-z][a-z0-9-]*:/ { in_job = 0 } in_job { print }' "$workflow" \
  | sed -n "s/^          - { runtime: '\\([^']*\\)', model: '[^']\\{1,\\}', runner: '\\([^']*\\)', class: \\([a-z-]*\\) }\$/\\1 \\2 \\3/p")"
[ -n "$rows" ] || fail "$workflow: no row of the ios-simulator job was found"
want="newest macos-15 base"
while IFS=$'\t' read -r version _ runner; do
  case "$pending" in *" $version "*) continue ;; esac
  class=pair-wise
  [ "$version" = 15.5 ] && class=base
  want="$want"$'\n'"$version $runner $class"
done <<< "$lines"
[ "$rows" = "$want" ] || { diff <(printf '%s\n' "$want") <(printf '%s\n' "$rows") >&2 || true; fail "the rows of the ios-simulator job are not the table's lines (runtime, runner, class), want first"; }
ok "the ios-simulator job has newest and one row for every line that can run, with its runner and class"

echo "runtimes_test: all cases pass"
