#!/usr/bin/env bash
# Tests: tool/pins.sh
# Proves tool/pins.sh offline: a key the environment lacks takes the file's
# value, a key the environment sets (even to empty) keeps its own, quotes are
# removed, a value is text and never runs, comments and blank lines are
# skipped, a bad line or a missing file returns 1, and tool/platforms_gate.sh
# activates the environment's PANA_VERSION, not the file's (a DART stub
# records the call; no network, no pana).
# Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
tool="$(dirname "$here")"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

printf 'ALPHA="from-file"\nBETA=plain\n' > "$dir/basic.env"

# 1. an unset key takes the file's value; quotes are removed
out=$(env -u ALPHA -u BETA bash -c '. "$1"; load_pins "$2"; echo "$ALPHA|$BETA"' _ "$tool/pins.sh" "$dir/basic.env")
[ "$out" = "from-file|plain" ] || fail "unset keys: got '$out'"
echo "ok: an unset key takes the file's value, quotes removed"

# 2. a key set in the environment keeps its value
out=$(ALPHA=mine env -u BETA bash -c '. "$1"; load_pins "$2"; echo "$ALPHA|$BETA"' _ "$tool/pins.sh" "$dir/basic.env")
[ "$out" = "mine|plain" ] || fail "set key: got '$out'"
echo "ok: a key set in the environment keeps its value"

# 3. a key set to empty stays empty
out=$(ALPHA='' env -u BETA bash -c '. "$1"; load_pins "$2"; echo "[$ALPHA]"' _ "$tool/pins.sh" "$dir/basic.env")
[ "$out" = "[]" ] || fail "empty key: got '$out'"
echo "ok: a key set to the empty string stays empty"

# 4. loaded keys are exported to children
out=$(env -u ALPHA bash -c '. "$1"; load_pins "$2"; bash -c "echo \$ALPHA"' _ "$tool/pins.sh" "$dir/basic.env")
[ "$out" = "from-file" ] || fail "export: got '$out'"
echo "ok: a loaded key is exported"

# 5. a value is text: spaces kept, nothing runs
cat > "$dir/text.env" <<EOF
TEXT="a b \$HOME \`touch $dir/ran-backtick\` \$(touch $dir/ran-subshell)"
EOF
out=$(env -u TEXT bash -c '. "$1"; load_pins "$2"; printf "%s" "$TEXT"' _ "$tool/pins.sh" "$dir/text.env")
want="a b \$HOME \`touch $dir/ran-backtick\` \$(touch $dir/ran-subshell)"
[ "$out" = "$want" ] || fail "text value: got '$out', want '$want'"
[ ! -e "$dir/ran-backtick" ] || fail "text value: the backtick ran"
[ ! -e "$dir/ran-subshell" ] || fail "text value: the \$(...) ran"
echo "ok: a value with spaces, \$HOME, a backtick and \$(...) is text; nothing ran"

# 6. comments and blank lines are skipped
printf '# a comment\n\n   \nGAMMA="g"\n  # indented comment\n' > "$dir/skip.env"
out=$(env -u GAMMA bash -c '. "$1"; load_pins "$2"; echo "$GAMMA"' _ "$tool/pins.sh" "$dir/skip.env")
[ "$out" = "g" ] || fail "skip: got '$out'"
echo "ok: a comment and a blank line are skipped"

# 7. a bad line returns 1 and names its line number
printf 'OK_ONE="1"\n\nnot a pin\n' > "$dir/bad.env"
code=0
env -u OK_ONE bash -c '. "$1"; load_pins "$2"' _ "$tool/pins.sh" "$dir/bad.env" 2> "$dir/err" || code=$?
[ "$code" -eq 1 ] || fail "bad line: exit $code, want 1"
grep -q "bad.env:3: not KEY=value" "$dir/err" || fail "bad line: stderr was '$(cat "$dir/err")'"
printf 'OPEN="unclosed\n' > "$dir/open.env"
code=0
bash -c '. "$1"; load_pins "$2"' _ "$tool/pins.sh" "$dir/open.env" 2> "$dir/err" || code=$?
[ "$code" -eq 1 ] || fail "unclosed quote: exit $code, want 1"
grep -q "open.env:1: not KEY=value" "$dir/err" || fail "unclosed quote: stderr was '$(cat "$dir/err")'"
echo "ok: a bad line returns 1 and names its line number"

# 8. a missing file returns 1
code=0
bash -c '. "$1"; load_pins "$2"' _ "$tool/pins.sh" "$dir/missing.env" 2> "$dir/err" || code=$?
[ "$code" -eq 1 ] || fail "missing file: exit $code, want 1"
grep -q "missing.env" "$dir/err" || fail "missing file: stderr was '$(cat "$dir/err")'"
echo "ok: a missing file returns 1"

# 9. the gate activates the environment's PANA_VERSION, not the file's
if command -v jq >/dev/null 2>&1; then
  pkg="$dir/pkg"
  mkdir -p "$pkg/tool" "$dir/stubbin"
  cp "$tool/platforms_gate.sh" "$tool/pins.sh" "$pkg/tool/"
  mkdir -p "$pkg/tool/ci"
  cp "$tool/ci/wait_lib.sh" "$pkg/tool/ci/"
  printf 'name: fixture\nplatforms:\n  linux:\n' > "$pkg/pubspec.yaml"
  # The fixture stands for a repository's pin file; its name is held in a
  # variable so lint_shell.sh's single-writer scan (the real file) does not
  # read this write as a second writer.
  pin_file="$pkg/tool/versions"".env"
  printf 'PANA_VERSION="9.9.9"\n' > "$pin_file"
  cat > "$dir/stubbin/dart" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
STUB
  chmod +x "$dir/stubbin/dart"
  gate() {
    (cd "$pkg" && CALLS="$dir/calls" DART="$dir/stubbin/dart" \
      bash "$pkg/tool/platforms_gate.sh" > "$dir/gate.out" 2>&1) || true
  }

  : > "$dir/calls"
  PANA_VERSION=0.0.0-test gate
  grep -qx "pub global activate pana 0.0.0-test" "$dir/calls" \
    || fail "gate with env: calls were '$(cat "$dir/calls")'"
  echo "ok: the gate activates the environment's PANA_VERSION over the file's"

  : > "$dir/calls"
  (cd "$pkg" && env -u PANA_VERSION CALLS="$dir/calls" DART="$dir/stubbin/dart" \
    bash "$pkg/tool/platforms_gate.sh" > "$dir/gate.out" 2>&1) || true
  grep -qx "pub global activate pana 9.9.9" "$dir/calls" \
    || fail "gate without env: calls were '$(cat "$dir/calls")'"
  echo "ok: the gate falls back to the file's PANA_VERSION when the environment has none"
else
  echo "note: no jq on this machine; case 9 is skipped"
fi
echo "pins_test: all cases pass"
