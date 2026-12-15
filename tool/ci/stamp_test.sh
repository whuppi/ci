#!/usr/bin/env bash
# Tests: tool/stamp.sh
# Proves tool/stamp.sh offline on trees made by hand: the pinned ref found from
# the package's workflows, two refs refused, STAMP_REF overriding the search,
# a discovered main refused and STAMP_REF=main allowed, the files copied with
# their executable bit, a manifest file the archive lacks an error, --check
# clean and dirty, and an archive whose top folder has another name. Every run
# passes STAMP_ARCHIVE, so no case opens a connection.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
stamp="$here/../stamp.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The archive: a top folder of no relation to the repository's name, holding a
# tool/ with a manifest, two executable gates, a data file and a nested folder.
mkdir -p "$dir/stage/other-name-9.9.9/tool/support_matrix/lib"
stage="$dir/stage/other-name-9.9.9"
printf '%s\n' lint_shell.sh labels.json 'support_matrix/lib/rows.dart' stamp.sh > "$stage/tool/stamped-files.txt"
printf '#!/usr/bin/env bash\n# canonical lint gate\n' > "$stage/tool/lint_shell.sh"
printf '{"bug":{"color":"blue"}}\n' > "$stage/tool/labels.json"
printf 'class Rows {}\n' > "$stage/tool/support_matrix/lib/rows.dart"
printf '#!/usr/bin/env bash\n# the stamper\n' > "$stage/tool/stamp.sh"
chmod 755 "$stage/tool/lint_shell.sh" "$stage/tool/stamp.sh"
chmod 644 "$stage/tool/labels.json" "$stage/tool/stamped-files.txt"
tar -czf "$dir/archive.tar.gz" -C "$dir/stage" other-name-9.9.9

# A second archive: the manifest names a file it does not hold.
cp -R "$stage" "$dir/stage2"
printf 'gone.sh\n' >> "$dir/stage2/tool/stamped-files.txt"
tar -czf "$dir/archive-missing.tar.gz" -C "$dir" stage2

# pkg <name> [ref]: a package root whose two workflows pin ref.
pkg() {
  mkdir -p "$dir/$1/.github/workflows"
  cat > "$dir/$1/.github/workflows/pr.yml" <<YAML
jobs:
  checks:
    uses: whuppi/ci/.github/workflows/pr-checks.yml@$2
YAML
  cat > "$dir/$1/.github/workflows/release.yml" <<YAML
jobs:
  gate:
    uses: whuppi/ci/.github/workflows/release.yml@$2
YAML
}

# run <name> [VAR=value] [flag]: stamp from inside the package, every case on
# the local archive; $status and output in $dir/out, $dir/err. Words with = go
# to env, the rest to the script.
run() {
  local name="$1"; shift
  local vars=() args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      *=*) vars+=("$1") ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  status=0
  (cd "$dir/$name" && env STAMP_ARCHIVE="$dir/archive.tar.gz" ${vars[@]+"${vars[@]}"} bash "$stamp" ${args[@]+"${args[@]}"} > "$dir/out" 2> "$dir/err") || status=$?
}

# 1. The ref is found from the workflows; the files land with their modes; the
# archive's top folder name is never read.
pkg found v9.9.9
run found
[ "$status" = 0 ] || fail "a package pinning one ref everywhere exited $status: $(cat "$dir/out" "$dir/err")"
grep -F 'stamped tool/lint_shell.sh' "$dir/out" > /dev/null || fail "the gate line is missing: $(cat "$dir/out")"
grep -F 'stamped tool/support_matrix/lib/rows.dart' "$dir/out" > /dev/null || fail "the nested file line is missing: $(cat "$dir/out")"
grep -F 'stamped tool/stamp.sh' "$dir/out" > /dev/null || fail "the script did not stamp itself: $(cat "$dir/out")"
[ "$(grep -c '^stamped ' "$dir/out")" = 4 ] || fail "not four stamped lines: $(cat "$dir/out")"
[ -x "$dir/found/tool/lint_shell.sh" ] || fail "the copied gate lost its executable bit"
[ -x "$dir/found/tool/stamp.sh" ] || fail "the copied stamp.sh lost its executable bit"
[ ! -x "$dir/found/tool/labels.json" ] || fail "the copied data file became executable"
cmp -s "$stage/tool/labels.json" "$dir/found/tool/labels.json" || fail "the copied data file differs"
ok "the ref found from the workflows, four files copied with their modes, an archive top folder of another name"

# 2. The second run changes nothing and says unchanged for every file.
run found
[ "$status" = 0 ] || fail "stamping twice exited $status: $(cat "$dir/out" "$dir/err")"
[ "$(grep -c '^unchanged ' "$dir/out")" = 4 ] || fail "not four unchanged lines: $(cat "$dir/out")"
ok "a second stamp is all unchanged"

# 2b. A lost executable bit comes back: content unchanged, mode fixed, stamped.
chmod 644 "$dir/found/tool/lint_shell.sh"
run found
[ "$status" = 0 ] || fail "restoring a mode exited $status: $(cat "$dir/out" "$dir/err")"
grep -F 'stamped tool/lint_shell.sh' "$dir/out" > /dev/null || fail "the mode fix is not reported: $(cat "$dir/out")"
[ -x "$dir/found/tool/lint_shell.sh" ] || fail "the executable bit did not come back"
ok "a copied gate whose executable bit was lost is fixed by a stamp"

# 3. Two refs are refused, each file and ref printed, nothing copied.
pkg split v1.0.0
printf 'jobs:\n  gate:\n    uses: whuppi/ci/.github/workflows/release.yml@v8.0.0\n' > "$dir/split/.github/workflows/release.yml"
run split
[ "$status" = 1 ] || fail "two refs exited $status, expected 1"
grep -F '.github/workflows/pr.yml: v1.0.0' "$dir/err" > /dev/null || fail "the first file is not printed: $(cat "$dir/err")"
grep -F '.github/workflows/release.yml: v8.0.0' "$dir/err" > /dev/null || fail "the second file is not printed: $(cat "$dir/err")"
[ ! -e "$dir/split/tool" ] || fail "a refused run copied files anyway"
ok "two refs refused with each file and ref printed"

# 4. STAMP_REF overrides the search: the same split package stamps.
run split STAMP_REF=v9.9.9
[ "$status" = 0 ] || fail "STAMP_REF over a split package exited $status: $(cat "$dir/out" "$dir/err")"
grep -F 'from whuppi/ci@v9.9.9' "$dir/out" > /dev/null || fail "the override ref is not in the summary: $(cat "$dir/out")"
ok "STAMP_REF overrides the search"

# 5. A discovered main is refused; STAMP_REF=main is the named exception.
pkg moving main
run moving
[ "$status" = 1 ] || fail "a discovered main exited $status, expected 1"
grep -F 'a moving ref is not a pin' "$dir/err" > /dev/null || fail "the refusal names no reason: $(cat "$dir/err")"
[ ! -e "$dir/moving/tool" ] || fail "a refused main stamped anyway"
run moving STAMP_REF=main
[ "$status" = 0 ] || fail "STAMP_REF=main exited $status: $(cat "$dir/out" "$dir/err")"
[ -f "$dir/moving/tool/stamp.sh" ] || fail "STAMP_REF=main copied nothing"
ok "a discovered main refused; STAMP_REF=main allowed"

# 6. A manifest file the archive lacks is an error, named.
status=0
(cd "$dir/found" && env STAMP_ARCHIVE="$dir/archive-missing.tar.gz" bash "$stamp" > "$dir/out" 2> "$dir/err") || status=$?
[ "$status" = 1 ] || fail "an archive missing a manifest file exited $status, expected 1"
grep -F 'gone.sh' "$dir/err" > /dev/null || fail "the missing file is not named: $(cat "$dir/err")"
ok "a manifest file the archive lacks is an error"

# 7. --check: clean after a stamp, exit 0, copying nothing.
run found --check
[ "$status" = 0 ] || fail "--check on a clean tree exited $status: $(cat "$dir/out" "$dir/err")"
grep -F 'tool/ matches whuppi/ci@v9.9.9' "$dir/out" > /dev/null || fail "the clean line is missing: $(cat "$dir/out")"
ok "--check passes a clean tree"
chmod 644 "$dir/found/tool/stamp.sh"
run found --check
[ "$status" = 0 ] || fail "--check judged a lost executable bit, which pr-checks does not: $status"
[ ! -x "$dir/found/tool/stamp.sh" ] || fail "--check changed a file's mode"
run found
[ -x "$dir/found/tool/stamp.sh" ] || fail "a stamp did not give back a lost executable bit"
ok "--check changes no mode; a stamp gives a lost executable bit back"

# 8. --check: one edited copy and one deleted copy, each named, exit 1.
printf 'edited by hand\n' >> "$dir/found/tool/labels.json"
rm "$dir/found/tool/lint_shell.sh"
run found --check
[ "$status" = 1 ] || fail "--check on a dirty tree exited $status, expected 1"
grep -F 'differs tool/labels.json' "$dir/out" > /dev/null || fail "the differed file is not named: $(cat "$dir/out")"
grep -F 'missing tool/lint_shell.sh' "$dir/out" > /dev/null || fail "the missing file is not named: $(cat "$dir/out")"
cmp -s "$stage/tool/stamp.sh" "$dir/found/tool/stamp.sh" || fail "--check copied something"
ok "--check prints differs and missing and copies nothing"

# 9. The canonical manifest carries tool/stamp.sh itself, and a package with no
# uses: line is pointed at STAMP_REF.
grep -Fx 'stamp.sh' "$here/../stamped-files.txt" > /dev/null || fail "tool/stamped-files.txt does not list stamp.sh"
mkdir -p "$dir/bare"
status=0
(cd "$dir/bare" && env STAMP_ARCHIVE="$dir/archive.tar.gz" bash "$stamp" > "$dir/out" 2> "$dir/err") || status=$?
[ "$status" = 1 ] || fail "a package with no workflow pin exited $status, expected 1"
grep -F 'pass STAMP_REF=<tag>' "$dir/err" > /dev/null || fail "the bare package gets no direction: $(cat "$dir/err")"
ok "the manifest stamps itself; a package with no pin is told to pass STAMP_REF"

# The manifest of this repository: no line twice, and every Dart file that a
# stamped Dart file of the support tool imports is stamped too, so the tool
# a package carries compiles.
manifest="$here/../stamped-files.txt"
dup="$(grep -v '^#' "$manifest" | grep . | sort | uniq -d)"
[ -z "$dup" ] || fail "tool/stamped-files.txt lists a file twice: $dup"
missing=""
for f in $(grep -E '^support_matrix/(bin|lib)/.*\.dart$' "$manifest"); do
  for imp in $(sed -n "s/^import '\([^:']*\.dart\)';/\1/p" "$here/../$f"); do
    rel="$(dirname "$f")/$imp"
    rel="$(printf '%s' "$rel" | sed -e 's#/\./#/#g' -e 's#[^/]*/\.\./##g')"
    grep -qxF "$rel" "$manifest" || missing="$missing ${f} imports ${rel};"
  done
  # The tool's own package imports, package:support_matrix/<path>, are
  # lib/<path> of the stamped package.
  for imp in $(sed -n "s/^import 'package:support_matrix\/\([^']*\.dart\)'.*/\1/p" "$here/../$f"); do
    rel="support_matrix/lib/$imp"
    grep -qxF "$rel" "$manifest" || missing="$missing ${f} imports ${rel};"
  done
done
[ -z "$missing" ] || fail "a stamped Dart file imports a file tool/stamped-files.txt does not list:$missing"
ok "tool/stamped-files.txt lists no file twice, and every import of a stamped Dart file is stamped"

echo "stamp_test: all cases pass"
