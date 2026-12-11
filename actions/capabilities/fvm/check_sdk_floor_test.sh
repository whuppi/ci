#!/usr/bin/env bash
# Proves check_sdk_floor.sh offline, with stubs for the floor's dart and for fvm.
#
# The check decides one thing: the floor SDK's dart, named by FVM_FLOOR_DART,
# runs a different Dart from the pinned one. Covers: two different Dart
# versions pass and print both; the same Dart for both fails; a command that
# prints no Dart version fails; an empty FVM_FLOOR_DART fails and names the
# variable; a missing pin file fails; `fvm dart` runs in the package folder,
# the parent of the pin file's folder.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/pkg/tool"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# fvm dart --version answers PINNED_DART, the floor's dart FLOOR_DART; each
# prints `Dart SDK version: ...` unless the variable is empty.
cat > "$dir/bin/fvm" <<'STUB'
#!/usr/bin/env bash
echo "pwd $PWD" >> "$FVM_LOG"
echo "fvm $*" >> "$FVM_LOG"
[ -z "$PINNED_DART" ] || echo "Dart SDK version: $PINNED_DART (stable) on \"linux_x64\""
exit 0
STUB
cat > "$dir/floor-dart" <<'STUB'
#!/usr/bin/env bash
echo "floor-dart $*" >> "$FVM_LOG"
[ -z "$FLOOR_DART" ] || echo "Dart SDK version: $FLOOR_DART (stable) on \"linux_x64\""
exit 0
STUB
chmod +x "$dir/bin/fvm" "$dir/floor-dart"
printf 'FLUTTER_FLOOR_VERSION="3.47.5"\n' > "$dir/pkg/tool/pins.env"

# run <expected exit> <floor dart> <pinned dart> [VAR=value...]
run() {
  local want="$1" got=0
  shift
  : > "$dir/log"
  (cd "$dir" && env FVM_LOG="$dir/log" FLOOR_DART="$1" PINNED_DART="$2" FVM_FLOOR_DART="$dir/floor-dart" \
    SDK_FLOOR_PINS="$dir/pkg/tool/pins.env" PATH="$dir/bin:$PATH" "${@:3}" \
    bash "$here/check_sdk_floor.sh" > "$dir/out" 2>&1) || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "exit $got, expected $want"; fi
}
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

run 0 3.13.4 3.14.0
has "$dir/out" "floor: Dart SDK version: 3.13.4"
has "$dir/out" "pinned: Dart SDK version: 3.14.0"
has "$dir/log" "floor-dart --version"
has "$dir/log" "fvm dart --version"
has "$dir/log" "pwd $dir/pkg"
ok "two different Dart versions pass, and fvm runs in the package folder"

run 1 3.14.0 3.14.0
has "$dir/out" "::error::sdk-floor: the floor SDK and the pinned SDK both run Dart SDK version: 3.14.0"
ok "the same Dart for both fails"

run 1 "" 3.14.0
has "$dir/out" "floor-dart --version printed no Dart version"
run 1 3.13.4 ""
has "$dir/out" "fvm dart --version printed no Dart version"
ok "a command that prints no Dart version fails"

run 1 3.13.4 3.14.0 FVM_FLOOR_DART=
has "$dir/out" "FVM_FLOOR_DART is empty"
ok "an empty FVM_FLOOR_DART fails and names the variable"

run 1 3.13.4 3.14.0 SDK_FLOOR_PINS="$dir/nothing.env"
has "$dir/out" "the pin file $dir/nothing.env cannot be read"
ok "a missing pin file fails"

echo "check_sdk_floor_test: all cases pass"
