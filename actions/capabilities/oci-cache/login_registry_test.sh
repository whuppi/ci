#!/usr/bin/env bash
# Proves login_registry.sh offline: a stub oras records what it was called with and what
# it read on stdin. Covers: the registry and user reach oras as arguments, the
# token reaches it only on stdin, the token is in no argument and in no printed
# line, and a failed login stops the script.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/bin/oras" <<'STUB'
#!/usr/bin/env bash
echo "$*" > "$DIR/args"
cat > "$DIR/stdin"
echo "stub oras output with $TOKEN"
[ -z "${ORAS_FAIL:-}" ] || exit 1
STUB
chmod +x "$dir/bin/oras"

token="s3cret-token-value"
got=0
env DIR="$dir" TOKEN="$token" INPUTS_REGISTRY=ghcr.io ACTOR=octocat PATH="$dir/bin:$PATH" \
  bash "$here/login_registry.sh" > "$dir/out" 2>&1 || got=$?
[ "$got" = 0 ] || { cat "$dir/out" >&2; fail "login exited $got"; }
[ "$(cat "$dir/args")" = "login ghcr.io --username octocat --password-stdin" ] || { cat "$dir/args" >&2; fail "oras arguments"; }
ok "oras gets the registry, the user and --password-stdin"
[ "$(cat "$dir/stdin")" = "$token" ] || fail "the token did not reach oras on stdin"
ok "the token reaches oras on stdin, without a newline"
if grep -F "$token" "$dir/args" "$dir/out" >/dev/null; then fail "the token is in an argument or in the output"; fi
[ "$(cat "$dir/out")" = "logged in to ghcr.io as octocat" ] || { cat "$dir/out" >&2; fail "printed lines"; }
ok "the token is in no argument and in no printed line; oras's own output is hidden"

got=0
env DIR="$dir" TOKEN="$token" INPUTS_REGISTRY=ghcr.io ACTOR=octocat ORAS_FAIL=1 PATH="$dir/bin:$PATH" \
  bash "$here/login_registry.sh" > "$dir/out" 2>&1 || got=$?
[ "$got" != 0 ] || fail "a failed login did not stop the script"
if grep -F "logged in" "$dir/out" >/dev/null; then fail "a failed login printed that it logged in"; fi
ok "a failed login stops the script before it says it logged in"
echo "login_registry_test: all cases pass"
