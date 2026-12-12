#!/usr/bin/env bash
# Tests: actions/capabilities/android-emulator/avdmanager_path.sh
# Runs it on a fake SDK: the pinned version present is printed and nothing is
# installed; a missing one is installed through sdkmanager first; Windows reads
# the .bat launchers; no sdkmanager, or an install that leaves no avdmanager,
# fails with a line that says so.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
# shellcheck source=/dev/null
source "$root/tool/versions.env"
v="$ANDROID_CMDLINE_TOOLS_VERSION"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

# sdk <name> <ext> [install]: a fake SDK whose old tools hold sdkmanager; with
# install, that sdkmanager makes cmdline-tools/<v> when asked for it.
sdk() {
  local s="$dir/$1" ext="$2"
  mkdir -p "$s/cmdline-tools/12.0/bin" "$s/cmdline-tools/12.0/lib"
  echo "not a program" > "$s/cmdline-tools/12.0/lib/sdkmanager-classpath.jar"
  {
    echo '#!/usr/bin/env bash'
    echo 'echo "sdkmanager $*" >> "$LOG"'
    if [ "${3:-}" = install ]; then
      echo "case \"\$*\" in \"cmdline-tools;$v\") mkdir -p \"$s/cmdline-tools/$v/bin\"; : > \"$s/cmdline-tools/$v/bin/avdmanager$ext\" ;; esac"
    fi
  } > "$s/cmdline-tools/12.0/bin/sdkmanager$ext"
  : > "$s/cmdline-tools/12.0/bin/avdmanager$ext"
  chmod +x "$s/cmdline-tools/12.0/bin/sdkmanager$ext"
}

run() { # run <sdk> [bat]: sets $status, output in $dir/out and $dir/err
  : > "$dir/log"
  status=0
  env -u RESULT_FILE ANDROID_HOME="$dir/$1" LOG="$dir/log" bash "$here/avdmanager_path.sh" ${2:+"$2"} > "$dir/out" 2> "$dir/err" || status=$?
}

sdk present ""
mkdir -p "$dir/present/cmdline-tools/$v/bin"; : > "$dir/present/cmdline-tools/$v/bin/avdmanager"
run present
[ "$status" = 0 ] || fail "a present pinned version exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/out")" = "$dir/present/cmdline-tools/$v/bin/avdmanager" ] || fail "the pinned avdmanager is not printed: $(cat "$dir/out")"
[ ! -s "$dir/log" ] || fail "a present version installed something: $(cat "$dir/log")"
ok "the pinned version present is printed, never the runner's own older one, and nothing is installed"

sdk missing "" install
run missing
[ "$status" = 0 ] || fail "a missing pinned version exited $status: $(cat "$dir/err")"
grep -Fx "sdkmanager cmdline-tools;$v" "$dir/log" > /dev/null || fail "the pinned version was not installed: $(cat "$dir/log")"
[ "$(cat "$dir/out")" = "$dir/missing/cmdline-tools/$v/bin/avdmanager" ] || fail "the installed avdmanager is not printed: $(cat "$dir/out")"
ok "a missing pinned version is installed through the runner's sdkmanager, then printed"

sdk win ".bat" install
run win bat
[ "$status" = 0 ] || fail "Windows exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/out")" = "$dir/win/cmdline-tools/$v/bin/avdmanager.bat" ] || fail "Windows did not print the .bat: $(cat "$dir/out")"
ok "Windows installs and prints the .bat launcher"

sdk broken "" ""
run broken
[ "$status" = 1 ] || fail "an install that leaves no avdmanager exited $status, expected 1"
grep -F "gave no" "$dir/err" > /dev/null || fail "the missing avdmanager is not said: $(cat "$dir/err")"
mkdir -p "$dir/none/cmdline-tools"
run none
[ "$status" = 1 ] || fail "no sdkmanager exited $status, expected 1"
grep -F "no sdkmanager" "$dir/err" > /dev/null || fail "no sdkmanager is not said: $(cat "$dir/err")"
ok "no sdkmanager, or an install that leaves no avdmanager, fails and says which"

echo "avdmanager_path_test: all cases pass"
