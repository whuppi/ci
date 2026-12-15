#!/usr/bin/env bash
# Tests: tool/ci_tool.sh
# Offline: the remote is a local repository served by file://, tagged v11.0.0; a git
# stub on PATH records each git call's arguments and can fail a fetch the way a
# stall does. Covers: the first run fetches the pinned tag, records its commit and
# leaves no git folder in the tree; a later run fetches nothing; CI_TOOL_ROOT is
# used with no fetch; a missing tool and a path that climbs are refused; the pin is
# read from the workflows, and two refs, main, no pin and a tag that does not exist
# are refused; a refresh of a tag that moved is refused naming both commits, and a
# refresh of the same commit changes nothing; a fresh clone takes the tag's current
# commit; the fetch gets the stall limit as git arguments, and a stalled fetch fails
# naming the ref and the limit, leaving no folder; --root prints the tree's path alone,
# from CI_TOOL_ROOT or from one fetch, and a second call fetches nothing. Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
wrapper="$here/../ci_tool.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/home"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
real_git=$(command -v git)

# The remote: a repository holding tool/lint_shell.sh, tagged v11.0.0.
remote="$dir/remote"
mkdir -p "$remote/tool"
git init -q "$remote"
printf '#!/usr/bin/env bash\necho "lint $* from the one tree"\n' > "$remote/tool/lint_shell.sh"
chmod +x "$remote/tool/lint_shell.sh"
git -C "$remote" add -A
git -C "$remote" -c user.name=test -c user.email=test@example.invalid commit -q -m one
git -C "$remote" tag v11.0.0
tag_one=$(git -C "$remote" rev-parse 'v11.0.0^{commit}')

# A package whose workflows pin the tag, and the wrapper's stub git.
pin() { # pin <dir> <ref>: the workflows of <dir>, pinning whuppi/ci at <ref>
  mkdir -p "$1/.github/workflows"
  printf 'jobs:\n  a:\n    steps:\n      - uses: whuppi/ci/actions/row-run@%s\n' "$2" > "$1/.github/workflows/pr-checks.yml"
}
pkg="$dir/pkg"
pin "$pkg" v11.0.0
mkdir -p "$dir/stub"
cat > "$dir/stub/git" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GIT_LOG"
case " $* " in
  *" fetch "*) [ -z "${STUB_STALL:-}" ] || { echo "error: RPC failed; the stream stalled" >&2; exit 128; } ;;
esac
exec "$REAL_GIT" "$@"
STUB
chmod +x "$dir/stub/git"

# run <dir> [VAR=value…] -- <args…>: runs the wrapper from <dir> with a clean
# environment; its output lands in $dir/out and its status in $status.
run() {
  local d="$1" envs=()
  shift
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  status=0
  (cd "$d" && env -i PATH="$PATH" HOME="$dir/home" GIT_LOG="$dir/git.log" REAL_GIT="$real_git" \
     ${envs[@]+"${envs[@]}"} bash "$wrapper" "$@") > "$dir/out" 2>&1 || status=$?
}

tree="$pkg/.ci-tool/v11.0.0"
url="file://$remote"

# --- the first run fetches and records the commit -----------------------------

run "$pkg" CI_TOOL_URL="$url" -- tool/lint_shell.sh a b
[ "$status" = 0 ] || fail "the first run exited $status: $(cat "$dir/out")"
grep -F "lint a b from the one tree" "$dir/out" > /dev/null || fail "the tool did not run: $(cat "$dir/out")"
[ "$(cat "$tree/.commit")" = "$tag_one" ] || fail "the commit recorded is not the tag's: $(cat "$tree/.commit")"
[ ! -e "$tree/.git" ] || fail "the tree holds a git folder"
[ "$(ls -A "$pkg/.ci-tool")" = v11.0.0 ] || fail "a fetch left a folder behind: $(ls -A "$pkg/.ci-tool")"
ok "the first run fetches the pinned tag, records its commit and leaves the tree bare"

# --- a later run fetches nothing ----------------------------------------------

run "$pkg" CI_TOOL_URL="file://$dir/gone" -- tool/lint_shell.sh c
[ "$status" = 0 ] || fail "a run with the folder present exited $status: $(cat "$dir/out")"
grep -F "lint c from the one tree" "$dir/out" > /dev/null || fail "the folder's tool did not run: $(cat "$dir/out")"
ok "with the folder present, a run needs no remote and runs the folder's tool"

# --- CI_TOOL_ROOT ------------------------------------------------------------

mkdir -p "$dir/root/tool" "$dir/empty"
printf '#!/usr/bin/env bash\necho "lint from root"\n' > "$dir/root/tool/lint_shell.sh"
chmod +x "$dir/root/tool/lint_shell.sh"
run "$dir/empty" CI_TOOL_ROOT="$dir/root" -- tool/lint_shell.sh
[ "$status" = 0 ] || fail "CI_TOOL_ROOT exited $status: $(cat "$dir/out")"
grep -F "lint from root" "$dir/out" > /dev/null || fail "CI_TOOL_ROOT's tool did not run: $(cat "$dir/out")"
grep -F "(CI_TOOL_ROOT)" "$dir/out" > /dev/null || fail "the run does not say it used CI_TOOL_ROOT: $(cat "$dir/out")"
[ ! -e "$dir/empty/.ci-tool" ] || fail "CI_TOOL_ROOT fetched a tree"
ok "CI_TOOL_ROOT runs its tree, says so, and fetches nothing"

# --- refusals ---------------------------------------------------------------

run "$pkg" CI_TOOL_URL="$url" -- tool/missing.sh
[ "$status" = 1 ] || fail "a missing tool exited $status"
grep -F "tool/missing.sh is not in" "$dir/out" > /dev/null || fail "a missing tool is not named: $(cat "$dir/out")"
ok "a tool the tree lacks fails naming it"

run "$pkg" CI_TOOL_URL="$url" -- ../escape.sh
[ "$status" = 2 ] || fail "a path that climbs exited $status"
grep -F "must be relative" "$dir/out" > /dev/null || fail "a climbing path is not refused: $(cat "$dir/out")"
ok "a tool path that climbs out of the tree is refused"

run "$pkg" CI_TOOL_URL="$url" -- /etc/passwd
[ "$status" = 2 ] || fail "an absolute path exited $status"
ok "an absolute tool path is refused"

two="$dir/two"
pin "$two" v11.0.0
printf '      - uses: whuppi/ci/actions/row-setup@v10.0.0\n' >> "$two/.github/workflows/pr-checks.yml"
run "$two" CI_TOOL_URL="$url" -- tool/lint_shell.sh
[ "$status" = 1 ] || fail "two refs exited $status"
grep -F "more than one ref" "$dir/out" > /dev/null || fail "two refs not refused: $(cat "$dir/out")"
grep -F "v10.0.0" "$dir/out" > /dev/null || fail "two refs not both named: $(cat "$dir/out")"
grep -F "v11.0.0" "$dir/out" > /dev/null || fail "two refs not both named: $(cat "$dir/out")"
ok "two refs in the workflows are refused, both named"

mainpin="$dir/main"
pin "$mainpin" main
run "$mainpin" CI_TOOL_URL="$url" -- tool/lint_shell.sh
[ "$status" = 1 ] || fail "main exited $status"
grep -F "refused: the workflows pin whuppi/ci at main" "$dir/out" > /dev/null || fail "main not refused: $(cat "$dir/out")"
ok "a pin of main is refused"

nopin="$dir/nopin"
mkdir -p "$nopin/.github/workflows"
printf 'jobs: {}\n' > "$nopin/.github/workflows/pr-checks.yml"
run "$nopin" CI_TOOL_URL="$url" -- tool/lint_shell.sh
[ "$status" = 1 ] || fail "no pin exited $status"
grep -F "no whuppi/ci uses: line" "$dir/out" > /dev/null || fail "no pin not named: $(cat "$dir/out")"
ok "no whuppi/ci uses: line is refused, naming CI_TOOL_ROOT"

absent="$dir/absent"
pin "$absent" v99.0.0
run "$absent" CI_TOOL_URL="$url" -- tool/lint_shell.sh
[ "$status" = 1 ] || fail "a missing tag exited $status"
grep -F "the fetch of v99.0.0 from $url failed" "$dir/out" > /dev/null || fail "a missing tag is not named: $(cat "$dir/out")"
[ ! -e "$absent/.ci-tool/v99.0.0" ] || fail "a failed fetch left a tree"
ok "a tag the remote lacks fails naming it, and leaves no tree"

# --- refresh -----------------------------------------------------------------

run "$pkg" CI_TOOL_URL="$url" CI_TOOL_REFRESH=1 -- tool/lint_shell.sh
[ "$status" = 0 ] || fail "a refresh of the same commit exited $status: $(cat "$dir/out")"
[ "$(cat "$tree/.commit")" = "$tag_one" ] || fail "a refresh of the same commit changed the record"
ok "a refresh that resolves to the recorded commit changes nothing"

echo "moved" > "$remote/tool/moved.txt"
git -C "$remote" add -A
git -C "$remote" -c user.name=test -c user.email=test@example.invalid commit -q -m two
git -C "$remote" tag -f v11.0.0 > /dev/null
tag_two=$(git -C "$remote" rev-parse 'v11.0.0^{commit}')
[ "$tag_two" != "$tag_one" ] || fail "the test did not move the tag"

run "$pkg" CI_TOOL_URL="$url" -- tool/lint_shell.sh
[ "$status" = 0 ] || fail "a run without refresh exited $status: $(cat "$dir/out")"
[ "$(cat "$tree/.commit")" = "$tag_one" ] || fail "a run without refresh fetched the moved tag"
ok "without CI_TOOL_REFRESH a moved tag is not fetched"

run "$pkg" CI_TOOL_URL="$url" CI_TOOL_REFRESH=1 -- tool/lint_shell.sh
[ "$status" = 1 ] || fail "a refresh of a moved tag exited $status: $(cat "$dir/out")"
grep -F "$tag_two" "$dir/out" > /dev/null || fail "the new commit is not named: $(cat "$dir/out")"
grep -F "$tag_one" "$dir/out" > /dev/null || fail "the recorded commit is not named: $(cat "$dir/out")"
[ "$(cat "$tree/.commit")" = "$tag_one" ] || fail "a refused refresh changed the record"
ok "a refresh of a tag that moved is refused, naming both commits, and changes nothing"

rm -rf "$pkg/.ci-tool"
run "$pkg" CI_TOOL_URL="$url" -- tool/lint_shell.sh
[ "$status" = 0 ] || fail "a fresh clone exited $status: $(cat "$dir/out")"
[ "$(cat "$tree/.commit")" = "$tag_two" ] || fail "a fresh clone did not record the tag's current commit"
ok "a fresh clone takes the tag's current commit and records it"

# --- the stall limit ----------------------------------------------------------

rm -rf "$pkg/.ci-tool"
: > "$dir/git.log"
PATH="$dir/stub:$PATH" run "$pkg" CI_TOOL_URL="$url" CI_TOOL_STALL_LIMIT=7 -- tool/lint_shell.sh
[ "$status" = 0 ] || fail "the stubbed fetch exited $status: $(cat "$dir/out")"
grep -F -- "-c http.lowSpeedLimit=1000 -c http.lowSpeedTime=7 " "$dir/git.log" > /dev/null || fail "the fetch got no stall limit: $(cat "$dir/git.log")"
grep -F -- "fetch -q --depth 1 $url refs/tags/v11.0.0" "$dir/git.log" > /dev/null || fail "the fetch is not the tag alone: $(cat "$dir/git.log")"
ok "the fetch is a shallow fetch of the tag, given the stall limit as git's arguments"

rm -rf "$pkg/.ci-tool"
PATH="$dir/stub:$PATH" run "$pkg" CI_TOOL_URL="$url" CI_TOOL_STALL_LIMIT=7 STUB_STALL=1 -- tool/lint_shell.sh
[ "$status" = 1 ] || fail "a stalled fetch exited $status: $(cat "$dir/out")"
grep -F "the fetch of v11.0.0 from $url failed, or moved no bytes for CI_TOOL_STALL_LIMIT=7 seconds" "$dir/out" > /dev/null || fail "a stall is not named with its ref and limit: $(cat "$dir/out")"
[ ! -e "$tree" ] || fail "a stalled fetch left a tree"
[ -z "$(ls -A "$pkg/.ci-tool")" ] || fail "a stalled fetch left a folder: $(ls -A "$pkg/.ci-tool")"
ok "a stalled fetch fails naming the ref and the limit, and leaves nothing behind"

# --- --root: the tree's path, alone on stdout ---------------------------------

# root_out <dir> [VAR=value…]: runs the wrapper with --root from <dir>; its stdout
# lands in $dir/stdout alone, its stderr in $dir/err, its status in $status.
root_out() {
  local d="$1"
  shift
  status=0
  (cd "$d" && env -i PATH="$PATH" HOME="$dir/home" GIT_LOG="$dir/git.log" REAL_GIT="$real_git" \
     ${@+"$@"} bash "$wrapper" --root) > "$dir/stdout" 2> "$dir/err" || status=$?
}

rm -rf "$pkg/.ci-tool" "$dir/empty/.ci-tool"
root_out "$dir/empty" CI_TOOL_ROOT="$dir/root"
[ "$status" = 0 ] || fail "--root with CI_TOOL_ROOT exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/stdout")" = "$(cd "$dir/root" && pwd -P)" ] || fail "--root with CI_TOOL_ROOT printed: $(cat "$dir/stdout")"
[ "$(wc -l < "$dir/stdout" | tr -d ' ')" = 1 ] || fail "--root printed more than one line: $(cat "$dir/stdout")"
[ ! -e "$dir/empty/.ci-tool" ] || fail "--root with CI_TOOL_ROOT fetched a tree"
ok "--root with CI_TOOL_ROOT prints that tree's absolute path, alone, and fetches nothing"

: > "$dir/git.log"
PATH="$dir/stub:$PATH" root_out "$pkg" CI_TOOL_URL="$url"
[ "$status" = 0 ] || fail "--root with no CI_TOOL_ROOT exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/stdout")" = "$(cd "$pkg" && pwd -P)/.ci-tool/v11.0.0" ] || fail "--root printed: $(cat "$dir/stdout")"
[ "$(cat "$dir/stdout" | wc -l | tr -d ' ')" = 1 ] || fail "--root printed more than one line: $(cat "$dir/stdout")"
[ "$(grep -c ' fetch ' "$dir/git.log")" = 1 ] || fail "--root fetched $(grep -c ' fetch ' "$dir/git.log") times: $(cat "$dir/git.log")"
[ "$(cat "$tree/.commit")" = "$tag_two" ] || fail "--root recorded the wrong commit: $(cat "$tree/.commit")"
ok "--root with no CI_TOOL_ROOT fetches the pinned tag once and prints the folder, alone"

: > "$dir/git.log"
PATH="$dir/stub:$PATH" root_out "$pkg" CI_TOOL_URL="file://$dir/gone"
[ "$status" = 0 ] || fail "a second --root exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/stdout")" = "$(cd "$pkg" && pwd -P)/.ci-tool/v11.0.0" ] || fail "a second --root printed: $(cat "$dir/stdout")"
[ ! -s "$dir/git.log" ] || fail "a second --root ran git: $(cat "$dir/git.log")"
ok "a second --root with the folder present runs no git and prints the same folder"

status=0
(cd "$pkg" && env -i PATH="$PATH" HOME="$dir/home" REAL_GIT="$real_git" bash "$wrapper" --root tool/lint_shell.sh) \
  > "$dir/stdout" 2> "$dir/err" || status=$?
[ "$status" = 2 ] || fail "--root with a tool path exited $status"
[ ! -s "$dir/stdout" ] || fail "--root with a tool path printed: $(cat "$dir/stdout")"
ok "--root takes no tool path, and prints nothing for one"

echo "ci_tool_test: all cases pass"
