#!/usr/bin/env bash
# Tests: tool/verify_web_gate_dart.sh
# Proves the pure-Dart web gate offline: the gate sits in a folder of its own, as it
# does when a package runs it from .ci-tool/<ref>/, and runs from the package root,
# where it finds the showcase (example/main.dart by default, WEB_ENTRY otherwise) and
# compiles it under dart2js and dart2wasm. A DART stub records the folder and the
# arguments of each compile and answers 0. No network, no Dart SDK. Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
src="$(dirname "$here")"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

tool="$dir/ci/tool"
pkg="$dir/pkg"
mkdir -p "$tool" "$pkg/example" "$dir/stubbin"
cp "$src/verify_web_gate_dart.sh" "$tool/"
printf 'void main() {}\n' > "$pkg/example/main.dart"

cat > "$dir/stubbin/dart" <<'STUB'
#!/usr/bin/env bash
echo "$(pwd -P) $*" >> "$CALLS"
STUB
chmod +x "$dir/stubbin/dart"

# run <folder> [VAR=value…]: runs the gate from <folder>; its status is $status, its
# output $dir/out.
run() {
  local folder="$1"
  shift
  status=0
  (cd "$folder" && env CALLS="$dir/calls" DART="$dir/stubbin/dart" ${@+"$@"} \
    bash "$tool/verify_web_gate_dart.sh") > "$dir/out" 2>&1 || status=$?
}

: > "$dir/calls"
run "$pkg"
[ "$status" = 0 ] || fail "the default showcase: exit $status: $(cat "$dir/out")"
want="$(cd "$pkg" && pwd -P)"
case "$(sed -n 1p "$dir/calls")" in
  "$want compile js -o "*" example/main.dart") ;;
  *) fail "the dart2js compile did not run from the package root on example/main.dart: $(cat "$dir/calls")" ;;
esac
case "$(sed -n 2p "$dir/calls")" in
  "$want compile wasm -o "*" example/main.dart") ;;
  *) fail "the dart2wasm compile did not run from the package root on example/main.dart: $(cat "$dir/calls")" ;;
esac
ok "the default showcase compiles under dart2js and dart2wasm, from the package root"

run "$pkg" WEB_ENTRY=example/none.dart
[ "$status" = 2 ] || fail "a missing entry exited $status, want 2: $(cat "$dir/out")"
grep -qF "no entrypoint at example/none.dart" "$dir/out" || fail "a missing entry is not named: $(cat "$dir/out")"
ok "a WEB_ENTRY the package lacks is named, and the gate stops with status 2"

echo "verify_web_gate_dart_test: all cases pass"
