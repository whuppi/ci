#!/usr/bin/env bash
# Proves image_version.sh offline: the result lines for a set ImageVersion and
# ANDROID_HOME, the path converted by cygpath where there is one, and the error
# for each of the two variables when it is empty or missing.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/nobin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

printf '#!/usr/bin/env bash\nprintf "/c/converted%%s\\n" "$1"\n' > "$dir/bin/cygpath"
chmod +x "$dir/bin/cygpath"
# A PATH with no cygpath: the tools the script needs, linked into a folder.
for tool in bash env; do ln -s "$(command -v "$tool")" "$dir/nobin/$tool"; done

run() { # run <expected exit> <PATH> [VAR=value...]: result in $dir/result, output in $dir/out
  local want="$1" path="$2" got=0
  shift 2
  : > "$dir/result"
  env -i PATH="$path" RESULT_FILE="$dir/result" "$@" bash "$here/image_version.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want"; }
}

run 0 "$dir/nobin" ImageVersion=20260901.1 ANDROID_HOME=/usr/local/lib/android/sdk
printf 'runner-image=20260901.1\nsdk=/usr/local/lib/android/sdk\n' > "$dir/want"
cmp -s "$dir/result" "$dir/want" || { cat "$dir/result" >&2; fail "result lines differ"; }
ok "the runner image's version and the SDK root are written as they are where there is no cygpath"

run 0 "$dir/bin:$dir/nobin" ImageVersion=20260901.1 ANDROID_HOME='C:\Android\sdk'
printf 'runner-image=20260901.1\nsdk=/c/convertedC:\\Android\\sdk\n' > "$dir/want"
cmp -s "$dir/result" "$dir/want" || { cat "$dir/result" >&2; fail "cygpath result differs"; }
ok "the SDK root goes through cygpath where there is one"

run 1 "$dir/nobin" ImageVersion= ANDROID_HOME=/sdk
grep -F '::error::android-emulator: ImageVersion is empty on this runner; the SDK cache key cannot roll with image updates' "$dir/out" >/dev/null || fail "no ImageVersion error"
[ ! -s "$dir/result" ] || fail "a result was written with ImageVersion empty"
run 1 "$dir/nobin" ANDROID_HOME=/sdk
grep -F '::error::android-emulator: ImageVersion is empty' "$dir/out" >/dev/null || fail "no ImageVersion error when it is unset"
ok "an empty or unset ImageVersion fails, and nothing is written"

run 1 "$dir/nobin" ImageVersion=1 ANDROID_HOME=
grep -F '::error::android-emulator: ANDROID_HOME is empty on this runner; the SDK cache has no paths to archive' "$dir/out" >/dev/null || fail "no ANDROID_HOME error"
[ ! -s "$dir/result" ] || fail "a result was written with ANDROID_HOME empty"
ok "an empty ANDROID_HOME fails, and nothing is written"

# Without RESULT_FILE nothing is written.
env -i PATH="$dir/nobin" GITHUB_OUTPUT="$dir/gh-output" ImageVersion=7 ANDROID_HOME=/sdk bash "$here/image_version.sh"
[ ! -e "$dir/gh-output" ] || fail "GITHUB_OUTPUT got lines although RESULT_FILE was not set"
ok "without RESULT_FILE no result line is written"

echo "image_version_test: all cases pass"
