#!/usr/bin/env bash
# Tests of run_release.sh: a stub release.sh in a temporary root records its
# arguments, its working directory and what it was told to exit with. Offline.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $1${2:+: $2}" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$work/root/tool/ci" "$work/caller"
cat > "$work/root/tool/ci/release.sh" <<'EOF'
#!/usr/bin/env bash
{
  printf 'argc=%s\n' "$#"
  for a in "$@"; do printf 'arg=%s\n' "$a"; done
  printf 'pwd=%s\n' "$PWD"
} > "$STUB_LOG"
exit "${STUB_EXIT:-0}"
EOF

# run <mode> <tag>: runs run_release.sh from the caller's folder.
run() {
  : > "$work/log"
  (cd "$work/caller" && env -i PATH="$PATH" RELEASE_TOOL_ROOT="$work/root" STUB_LOG="$work/log" \
    ${3:+STUB_EXIT="$3"} INPUTS_MODE="$1" INPUTS_TAG="$2" bash "$here/run_release.sh")
}

run --gate ''
[ "$(cat "$work/log")" = "$(printf 'argc=1\narg=--gate\npwd=%s' "$(cd "$work/caller" && pwd -P)")" ] \
  || [ "$(cat "$work/log")" = "$(printf 'argc=1\narg=--gate\npwd=%s' "$work/caller")" ] \
  || fail "a mode alone is one argument, run in the caller's folder" "$(cat "$work/log")"
ok "a mode alone is one argument, run in the caller's folder"

run --discover v1.2.3
grep -qx 'argc=2' "$work/log" && grep -qx 'arg=--discover' "$work/log" && grep -qx 'arg=v1.2.3' "$work/log" \
  || fail "a mode and a tag are two arguments" "$(cat "$work/log")"
ok "a mode and a tag are two arguments"

# The mode comes first, then the tag.
[ "$(sed -n 2p "$work/log")" = "arg=--discover" ] && [ "$(sed -n 3p "$work/log")" = "arg=v1.2.3" ] \
  || fail "the mode comes before the tag" "$(cat "$work/log")"
ok "the mode comes before the tag"

code=0
run --gate '' 3 || code=$?
[ "$code" = 3 ] || fail "release.sh's exit status is the script's" "exit $code"
ok "release.sh's exit status is the script's"

# With no override the root is two folders above the script: a copy of the action
# in a temporary tree finds that tree's release.sh.
mkdir -p "$work/tree/actions/release-tool" "$work/tree/tool/ci"
cp "$here/run_release.sh" "$work/tree/actions/release-tool/run_release.sh"
cp "$here/../../tool/ci/capability_lib.sh" "$here/../../tool/ci/wait_lib.sh" "$work/tree/tool/ci/"
cp "$work/root/tool/ci/release.sh" "$work/tree/tool/ci/release.sh"
: > "$work/log"
(cd "$work/caller" && env -i PATH="$PATH" STUB_LOG="$work/log" INPUTS_MODE=--stamp-changelog INPUTS_TAG= \
  bash "$work/tree/actions/release-tool/run_release.sh")
grep -qx 'arg=--stamp-changelog' "$work/log" || fail "the default root is two folders above the script" "$(cat "$work/log")"
ok "the default root is two folders above the script"

echo "run_release_test: all cases pass"
