#!/usr/bin/env bash
# Tests: tool/verify_web_gate.sh
# Proves the Flutter web gate offline: the gate sits in a folder of its own, as it
# does when a package runs it from .ci-tool/<ref>/, and runs from the package root,
# where it builds example/ under dart2js and dart2wasm. A FLUTTER stub records the
# folder and the arguments of each build and answers 0. No network, no Flutter.
# Run by `make test-tools`.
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
cp "$src/verify_web_gate.sh" "$tool/"

cat > "$dir/stubbin/flutter" <<'STUB'
#!/usr/bin/env bash
echo "$(pwd -P) $*" >> "$CALLS"
STUB
chmod +x "$dir/stubbin/flutter"

# run <folder>: runs the gate from <folder>; its status is $status, its output $dir/out.
run() {
  status=0
  (cd "$1" && CALLS="$dir/calls" FLUTTER="$dir/stubbin/flutter" bash "$tool/verify_web_gate.sh") \
    > "$dir/out" 2>&1 || status=$?
}

: > "$dir/calls"
run "$pkg"
[ "$status" = 0 ] || fail "the gate exited $status: $(cat "$dir/out")"
want="$(cd "$pkg/example" && pwd -P)"
[ "$(sed -n 1p "$dir/calls")" = "$want build web --release" ] \
  || fail "the dart2js build did not run in the package's example/: $(cat "$dir/calls")"
[ "$(sed -n 2p "$dir/calls")" = "$want build web --wasm --release" ] \
  || fail "the dart2wasm build did not run in the package's example/: $(cat "$dir/calls")"
ok "the example builds under dart2js and dart2wasm, in the package's example/, from the package root"

echo "verify_web_gate_test: all cases pass"
