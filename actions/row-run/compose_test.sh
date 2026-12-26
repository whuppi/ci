#!/usr/bin/env bash
# Proves compose.sh offline: the run script it writes is, byte for byte, the
# expected text, for no env file and for an env file whose path holds a space. It then runs
# the written script with stubs of fvm and make, and checks it is executable.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The action's own ci tree, the folder above actions/: the script exports it as CI_TOOL_ROOT.
root="$(cd "$here/../.." && pwd)"
ct="export CI_TOOL_ROOT=$(printf '%q' "$root")"
# Every row's make target runs the pinned Dart through fvm.
dart_line='export DART="fvm dart"'

# The tail every written script ends with, as the step's here-document held it.
tail_text='set -uo pipefail
args=()
while IFS= read -r line; do args+=("$line"); done < "$ARGS_FILE"
echo "::group::flutter doctor -v"
fvm flutter doctor -v || true
echo "::endgroup::"
make "$1" "${args[@]+"${args[@]}"}"'

compose() { # compose <runner temp> <env file> [the row's fvm key]: writes $dir/make-run.sh
  rm -f "$dir/make-run.sh"
  RUN_SCRIPT="$dir/make-run.sh" RUNNER_TEMP="$1" INPUTS_ENV_FILE="$2" ROW_FVM="${3-true}" bash "$here/compose.sh"
}
same() { # same <file> <expected text>
  printf '%s\n' "$2" > "$dir/want"
  cmp -s "$1" "$dir/want" || { diff "$dir/want" "$1" >&2 || true; fail "$3"; }
}

# (a) no env file
compose "/var/run temp/x" ""
same "$dir/make-run.sh" '#!/usr/bin/env bash
ARGS_FILE=/var/run\ temp/x/make-args.txt
'"$ct"'
'"$dart_line"'
'"$tail_text" "(a) no env file: the written script differs from the expected text"
ok "no env file: the expected script, with CI_TOOL_ROOT set to the action's ci tree"

# (b) an env file whose path holds a space
compose "/var/run temp/x" "/tmp/dir with space/env.sh"
same "$dir/make-run.sh" '#!/usr/bin/env bash
ARGS_FILE=/var/run\ temp/x/make-args.txt
'"$ct"'
'"$dart_line"'
. /tmp/dir\ with\ space/env.sh
'"$tail_text" "(b) env file with a space: the written script differs from the expected text"
ok "env file with a space in its path: the expected script, with CI_TOOL_ROOT before the env file"

# (c) a row with fvm: false installed no SDK: no DART line and no doctor
compose "/var/run temp/x" "" false
same "$dir/make-run.sh" '#!/usr/bin/env bash
ARGS_FILE=/var/run\ temp/x/make-args.txt
'"$ct"'
set -uo pipefail
args=()
while IFS= read -r line; do args+=("$line"); done < "$ARGS_FILE"
make "$1" "${args[@]+"${args[@]}"}"' "(c) fvm false: the written script differs from the expected text"
ok "fvm false: no DART line and no flutter doctor, then make"

[ -x "$dir/make-run.sh" ] || fail "the written script is not executable"
ok "the written script is executable"

# The default target is /tmp/make-run.sh.
grep -F 'out="${RUN_SCRIPT:-/tmp/make-run.sh}"' "$here/compose.sh" >/dev/null || fail "the default file is not /tmp/make-run.sh"
ok "the default file is /tmp/make-run.sh"

# Run the written script: an env file sourced, doctor, then make with each word.
printf '#!/usr/bin/env bash\necho "fvm $*"\n' > "$dir/bin/fvm"
printf '#!/usr/bin/env bash\nfor a in "$@"; do printf "[%%s]\\n" "$a"; done\n' > "$dir/bin/make"
chmod +x "$dir/bin/fvm" "$dir/bin/make"
printf 'export FROM_ENV_FILE=yes\n' > "$dir/env.sh"
printf 'A=1\nB=two\n' > "$dir/args.txt"
compose "$dir" "$dir/env.sh"
sed "s#^ARGS_FILE=.*#ARGS_FILE=$dir/args.txt#" "$dir/make-run.sh" > "$dir/make-run-args.sh"
got="$(PATH="$dir/bin:$PATH" bash "$dir/make-run-args.sh" test-web)"
want='::group::flutter doctor -v
fvm flutter doctor -v
::endgroup::
[test-web]
[A=1]
[B=two]'
[ "$got" = "$want" ] || { printf 'got:\n%s\n' "$got" >&2; fail "the written script ran wrong"; }
ok "the written script runs doctor, then make with the target and each word"

echo "compose_test: all cases pass"
