#!/usr/bin/env bash
# Proves write_session_env.sh offline, in a temporary home: the file holds PATH, the
# named toolchain variables and the cd line, each quoted so that a source
# restores the exact value; a secret and an unrelated variable are left out;
# every shell's rc file sources the file once, however often the script runs.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/home" "$dir/work space"
env -i HOME="$dir/home" PATH="/usr/bin:/bin:/odd dir/bin" GITHUB_WORKSPACE="$dir/work space" \
  FVM_CACHE_PATH="/cache/with space" PUB_CACHE=/pub JAVA_HOME=/jdk ANDROID_HOME=/sdk FLUTTER_ROOT=/flutter \
  DEVELOPER_DIR=/xcode CARGO_HOME=/cargo RUSTUP_HOME=/rustup \
  GITHUB_TOKEN=tok-secret ACTIONS_RUNTIME_TOKEN=tok-runtime MY_SECRET=hunter2 PUB_CACHE_EXTRA=no JAVA_HOME_X64=no \
  bash "$here/write_session_env.sh" > "$dir/out"

f="$dir/home/.debug-ssh-env"
grep -F 'tok-' "$f" >/dev/null && fail "a token is in the session file"
grep -F hunter2 "$f" >/dev/null && fail "an unrelated variable is in the session file"
grep -F PUB_CACHE_EXTRA "$f" >/dev/null && fail "PUB_CACHE_EXTRA matched PUB_CACHE"
grep -F JAVA_HOME_X64 "$f" >/dev/null && fail "JAVA_HOME_X64 matched JAVA_HOME"
ok "no token, no unrelated variable, and the exact-name patterns stay exact"

# Sourcing the file restores each value, spaces included, and moves to the workspace.
got="$(env -i HOME="$dir/home" bash -c '. "$HOME/.debug-ssh-env"; printf "%s|%s|%s|%s|%s|%s\n" "$PATH" "$FVM_CACHE_PATH" "$PUB_CACHE" "$ANDROID_HOME" "$FLUTTER_ROOT" "$PWD"')"
want="/usr/bin:/bin:/odd dir/bin|/cache/with space|/pub|/sdk|/flutter|$dir/work space"
[ "$got" = "$want" ] || { printf 'got:  %s\nwant: %s\n' "$got" "$want" >&2; fail "sourcing the file restored the wrong values"; }
for v in DEVELOPER_DIR CARGO_HOME RUSTUP_HOME JAVA_HOME; do grep -F "export $v=" "$f" >/dev/null || fail "$v is not exported"; done
ok "sourcing the file restores PATH and the toolchain variables and starts in the workspace"

for rc in .bashrc .bash_profile .zshenv .profile; do
  [ "$(grep -c debug-ssh-env "$dir/home/$rc")" = 1 ] || fail "$rc does not source the file exactly once"
done
env -i HOME="$dir/home" PATH="$PATH" GITHUB_WORKSPACE="$dir/work space" bash "$here/write_session_env.sh" > "$dir/out2"
for rc in .bashrc .bash_profile .zshenv .profile; do
  [ "$(grep -c debug-ssh-env "$dir/home/$rc")" = 1 ] || fail "$rc sources the file twice after a second run"
done
ok "each rc file sources the file once, also after a second run"

lines="$(wc -l < "$dir/home/.debug-ssh-env" | tr -d ' ')"
# BSD wc pads its count with blanks; the line keeps them, so blanks are squeezed before the compare.
[ "$(tr -s ' ' < "$dir/out2")" = "session env: $lines lines in $dir/home/.debug-ssh-env" ] || { cat "$dir/out2" >&2; fail "the printed line differs"; }
ok "the printed line names the line count and the file"

echo "write_session_env_test: all cases pass"
