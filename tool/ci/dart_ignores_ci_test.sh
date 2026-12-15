#!/usr/bin/env bash
# Tests: tool/ci_tool.sh
# The Dart tools ignore the folder the wrapper fetches the tools into. A throwaway
# package holds .whuppi-ci/<ref>/ with a Dart file that fails analysis
# and is not formatted. Covers: dart analyze passes; dart format leaves the folder
# alone; dart pub get leaves the lock as it was; the same file under lib/ makes
# dart analyze fail, so the first case proves something. Needs the Dart SDK named
# by DART (the Makefile's; default dart): a missing SDK fails, it does not skip.
# Run by `make test-tools`.
set -euo pipefail

: "${DART:?DART is not set: this test needs the Dart SDK the Makefile names (DART, default dart)}"
read -r -a dart_cmd <<< "$DART"
command -v "${dart_cmd[0]}" >/dev/null 2>&1 || { echo "FAIL: no Dart SDK at ${dart_cmd[0]}" >&2; exit 1; }

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

pkg="$dir/pkg"
mkdir -p "$pkg/lib" "$pkg/.whuppi-ci/v1"
cat > "$pkg/pubspec.yaml" <<'EOF'
name: ci_ignore_probe
version: 0.0.1
publish_to: none
environment:
  sdk: ^3.0.0
EOF
printf 'int add(int a, int b) => a + b;\n' > "$pkg/lib/ok.dart"
printf "int   broken()=>'not an int';\n" > "$pkg/.whuppi-ci/v1/bad.dart"

cd "$pkg"
"${dart_cmd[@]}" pub get > "$dir/get1.log" 2>&1 || { cat "$dir/get1.log" >&2; fail "the first pub get failed"; }
before=$(cksum < pubspec.lock)

"${dart_cmd[@]}" analyze . > "$dir/analyze.log" 2>&1 || { cat "$dir/analyze.log" >&2; fail "dart analyze reads the .whuppi-ci folder"; }
grep -F "No issues found!" "$dir/analyze.log" > /dev/null || { cat "$dir/analyze.log" >&2; fail "dart analyze did not report no issues"; }
ok "dart analyze passes with a failing file under .whuppi-ci"

"${dart_cmd[@]}" format --output=none --set-exit-if-changed . > "$dir/format.log" 2>&1 || { cat "$dir/format.log" >&2; fail "dart format reads the .whuppi-ci folder"; }
ok "dart format leaves the unformatted file under .whuppi-ci alone"

"${dart_cmd[@]}" pub get > "$dir/get2.log" 2>&1 || { cat "$dir/get2.log" >&2; fail "the second pub get failed"; }
[ "$(cksum < pubspec.lock)" = "$before" ] || fail "dart pub get changed pubspec.lock"
ok "dart pub get leaves pubspec.lock unchanged"

cp .whuppi-ci/v1/bad.dart lib/control.dart
status=0
"${dart_cmd[@]}" analyze . > "$dir/control.log" 2>&1 || status=$?
[ "$status" -ne 0 ] || fail "control: the failing file under lib/ passed analysis, so the first case proves nothing"
ok "control: the same file under lib/ makes dart analyze fail"

echo "dart_ignores_ci_test: all cases pass"
