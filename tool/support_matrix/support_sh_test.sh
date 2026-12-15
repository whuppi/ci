#!/usr/bin/env bash
# Tests: tool/support_matrix/support.sh
# Proves support.sh offline: the one entry a package and ci run the support tool
# through. A copy of the tool's folder holds the entry, a stub stands in for the
# Dart command on PATH and a caller folder stands for a package root. The stub
# prints its arguments and working folder, logs each call and exits with
# $STUB_EXIT. Covers:
#   the tool runs from the caller's folder, with the program by its own path and
#     the arguments passed on in order
#   the exit code of the tool is the script's
#   pub get runs in the tool's folder first, only when its package config is missing
#   $DART names the command, and is a word list
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

pkg="$dir/pkg/tool/support_matrix"
mkdir -p "$pkg/bin" "$pkg/lib"
cp "$here/support.sh" "$pkg/support.sh"
cp "$here/pubspec.yaml" "$pkg/pubspec.yaml"
pkg_real="$(cd "$pkg" && pwd)"

caller="$dir/package"
mkdir -p "$caller"
caller_real="$(cd "$caller" && pwd)"

stub="$dir/stub"
mkdir -p "$stub"
log="$dir/calls.log"
cat > "$stub/dart" <<'STUB'
#!/usr/bin/env bash
emit() { printf '%s\n' "$1"; printf '%s\n' "$1" >> "${STUB_LOG:-/dev/null}"; }
emit "STUB-ARGS:$*"
emit "STUB-CWD:$PWD"
exit "${STUB_EXIT:-0}"
STUB
chmod +x "$stub/dart"

# Runs the entry from the caller's folder, as a package root runs it; prints
# what the stub said and exits with the entry's code.
run_entry() {
  : > "$log"
  (cd "$caller" && unset DART && STUB_LOG="$log" PATH="$stub:$PATH" bash "$pkg/support.sh" "$@")
}

out=$(run_entry check --flag value) || fail "the entry exits 0 when the tool does"
case "$out" in
  *"STUB-ARGS:run $pkg_real/bin/support_matrix.dart check --flag value"*) ;;
  *) fail "the program is run by its own path, with the arguments in order: $out" ;;
esac
case "$out" in
  *"STUB-CWD:$caller_real"*) ;;
  *) fail "the tool runs from the caller's folder, the package root: $out" ;;
esac

# pub get first, in the tool's folder, only when the package config is missing.
grep -qx 'STUB-ARGS:pub get' "$log" || fail "pub get runs when the package config is missing"
grep -qx "STUB-CWD:$pkg_real" "$log" || fail "pub get runs in the tool's own folder"
mkdir -p "$pkg/.dart_tool"
echo '{}' > "$pkg/.dart_tool/package_config.json"
out=$(run_entry check) || fail "the entry exits 0 with a package config"
grep -qx 'STUB-ARGS:pub get' "$log" && fail "pub get runs only when the package config is missing"
case "$out" in
  *"STUB-ARGS:run $pkg_real/bin/support_matrix.dart check"*) ;;
  *) fail "the tool runs with a package config: $out" ;;
esac

# The tool's exit code is the script's.
set +e
(cd "$caller" && unset DART && PATH="$stub:$PATH" STUB_EXIT=3 bash "$pkg/support.sh" check > /dev/null)
code=$?
set -e
[ "$code" -eq 3 ] || fail "the tool's exit code 3 is kept, got $code"

# $DART names the command, a word list included.
mkdir -p "$dir/other"
cat > "$dir/other/wrapped" <<'WRAP'
#!/usr/bin/env bash
printf 'WRAPPED:%s\n' "$*"
WRAP
chmod +x "$dir/other/wrapped"
out=$(cd "$caller" && PATH="$stub:$PATH" DART="$dir/other/wrapped inner" bash "$pkg/support.sh" write)
case "$out" in
  *"WRAPPED:inner run $pkg_real/bin/support_matrix.dart write"*) ;;
  *) fail "DART is honoured as a word list: $out" ;;
esac

echo "PASS: support.sh runs the tool from the package root, keeps its exit code, and honours DART"
echo "support_sh_test: all cases pass"
