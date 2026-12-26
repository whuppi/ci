#!/usr/bin/env bash
# Tests: tool/doc_samples/doc_samples.sh
# Proves doc_samples.sh offline, with a stub for the Dart command. Covers:
#   the tool runs from the caller's folder, by its own path, with the arguments
#     passed on in order, and nothing else is run (no pub get)
#   the exit code of the tool is the script's
#   $DART names the command, is a word list, and reaches the tool
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

caller="$dir/package"
mkdir -p "$caller" "$dir/stub"
caller_real="$(cd "$caller" && pwd)"
cat > "$dir/stub/dart" <<'STUB'
#!/usr/bin/env bash
printf 'args:%s\ncwd:%s\ndart:%s\n' "$*" "$PWD" "$DART"
exit "${STUB_EXIT:-0}"
STUB
chmod +x "$dir/stub/dart"
cp "$dir/stub/dart" "$dir/stub/wrapped"

out=$(cd "$caller" && unset DART && PATH="$dir/stub:$PATH" bash "$here/doc_samples.sh" check --only "a b.md")
want="args:$here/bin/doc_samples.dart check --only a b.md
cwd:$caller_real
dart:dart"
[ "$out" = "$want" ] || fail "one run of the tool, from the package root: $out"
echo "ok: the tool runs once, from the package root, with its arguments"

status=0
(cd "$caller" && unset DART && PATH="$dir/stub:$PATH" STUB_EXIT=2 bash "$here/doc_samples.sh" check > /dev/null) || status=$?
[ "$status" = 2 ] || fail "the tool's exit code 2 is kept, got $status"
echo "ok: the tool's exit code is kept"

out=$(cd "$caller" && DART="$dir/stub/wrapped inner" bash "$here/doc_samples.sh" web)
want="args:inner $here/bin/doc_samples.dart web
cwd:$caller_real
dart:$dir/stub/wrapped inner"
[ "$out" = "$want" ] || fail "DART is a word list and reaches the tool: $out"
echo "ok: DART is honoured as a word list"
echo "doc_samples_sh_test: all cases pass"
