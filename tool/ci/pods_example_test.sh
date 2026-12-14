#!/usr/bin/env bash
# Proves pods_example.sh offline, with stubs for fvm and pod on PATH.
# Covers: a passing install keeps its log and runs no pod install; a failing
# install prints pod install --verbose's own output and exits 1 whatever pod
# exits with; wiped removes the Pods folder after a passing build and leaves the
# rest of the app; a failing wiped build prints pod's output and exits 1; a mode
# that is neither, or a missing log, is refused with a usage line and runs no
# command. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
cat > "$dir/bin/fvm" <<'STUB'
#!/usr/bin/env bash
echo "fvm $*" >> "$CALLS"
case "$*" in
  "flutter create"*) mkdir -p example/macos ;;
  "flutter build macos --config-only")
    if [ -n "${STUB_BUILD_FAIL:-}" ]; then echo "Flutter: build failed" >&2; exit 1; fi
    echo "build output" ;;
esac
STUB
cat > "$dir/bin/pod" <<'STUB'
#!/usr/bin/env bash
echo "pod $*" >> "$CALLS"
echo "CocoaPods: the plugin's podspec is missing"
exit "${STUB_POD_EXIT:-0}"
STUB
chmod +x "$dir/bin/fvm" "$dir/bin/pod"

# fresh: an app with a Pods folder and a file beside it, and no calls yet.
fresh() {
  rm -rf "$dir/ws" "$dir/calls"
  mkdir -p "$dir/ws/example/macos/Pods"
  echo pod > "$dir/ws/example/macos/Pods/pod.txt"
  echo keep > "$dir/ws/example/macos/keep.txt"
  : > "$dir/calls"
}

# run <args>: the script in the workspace with the stubs on PATH; sets $status
# and the output in $dir/out. The caller's environment reaches the stubs.
run() {
  status=0
  (cd "$dir/ws" && PATH="$dir/bin:$PATH" CALLS="$dir/calls" \
    GITHUB_WORKSPACE="$dir/ws" bash "$here/pods_example.sh" "$@") > "$dir/out" 2>&1 || status=$?
}

fresh
run install "$dir/pods.log"
[ "$status" = 0 ] || fail "a passing install exited $status: $(cat "$dir/out")"
grep -F "build output" "$dir/pods.log" > /dev/null || fail "the log lacks the build output: $(cat "$dir/pods.log")"
grep -F "build output" "$dir/out" > /dev/null || fail "the job log lacks the build output: $(cat "$dir/out")"
if grep -F "pod " "$dir/calls" > /dev/null; then fail "a passing install ran pod: $(cat "$dir/calls")"; fi
ok "a passing install keeps its output in the log and the job log, and runs no pod install"

fresh
STUB_BUILD_FAIL=1 run install "$dir/pods.log"
[ "$status" = 1 ] || fail "a failing install exited $status, expected 1: $(cat "$dir/out")"
grep -F "::group::install: pod install --verbose" "$dir/out" > /dev/null || fail "no group for pod's output: $(cat "$dir/out")"
grep -F "CocoaPods: the plugin's podspec is missing" "$dir/out" > /dev/null || fail "pod's own error is not printed: $(cat "$dir/out")"
grep -F "::error::install: the macOS build failed" "$dir/out" > /dev/null || fail "no error line: $(cat "$dir/out")"
grep -Fx "pod install --verbose" "$dir/calls" > /dev/null || fail "pod install --verbose was not run: $(cat "$dir/calls")"
ok "a failing install prints pod install --verbose's output in a group and exits 1"

fresh
STUB_BUILD_FAIL=1 STUB_POD_EXIT=1 run install "$dir/pods.log"
[ "$status" = 1 ] || fail "a failing install with pod exiting 1 exited $status, expected 1"
grep -F "pod install --verbose exited 1" "$dir/out" > /dev/null || fail "pod's status is not printed: $(cat "$dir/out")"
ok "pod's own exit status is printed and the install still exits 1"

fresh
run wiped
[ "$status" = 0 ] || fail "a passing wiped exited $status: $(cat "$dir/out")"
[ ! -e "$dir/ws/example/macos/Pods" ] || fail "the Pods folder was not removed"
[ -f "$dir/ws/example/macos/keep.txt" ] || fail "a file beside Pods was removed"
ok "a passing wiped removes the Pods folder and leaves the rest of the app"

fresh
STUB_BUILD_FAIL=1 run wiped
[ "$status" = 1 ] || fail "a failing wiped exited $status, expected 1: $(cat "$dir/out")"
grep -F "CocoaPods: the plugin's podspec is missing" "$dir/out" > /dev/null || fail "wiped does not print pod's error: $(cat "$dir/out")"
grep -F "::error::wiped: the macOS build failed" "$dir/out" > /dev/null || fail "no wiped error line: $(cat "$dir/out")"
ok "a failing wiped prints pod's output and exits 1"

refused() {  # refused <args>: a usage refusal that runs nothing
  fresh
  run "$@"
  [ "$status" = 2 ] || fail "'$*' exited $status, expected 2: $(cat "$dir/out")"
  grep -F "usage: pods_example.sh" "$dir/out" > /dev/null || fail "'$*' has no usage line: $(cat "$dir/out")"
  [ ! -s "$dir/calls" ] || fail "'$*' ran a command: $(cat "$dir/calls")"
}
refused
refused bogus
refused install
refused install a b
refused wiped extra
ok "a mode that is neither, or the wrong arguments, is refused with a usage line and runs nothing"
echo "pods_example_test: all cases pass"
