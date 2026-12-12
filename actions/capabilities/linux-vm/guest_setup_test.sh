#!/usr/bin/env bash
# Proves guest_setup.sh offline. LINUX_VM_CI_ROOT names a folder of stub
# scripts at the table's paths; each stub logs its call and writes its result
# lines. Covers:
#   list      the keys of the table
#   order     the table's order, whatever the order asked, and stdin left alone
#   inputs    RUNNER_OS, RUNNER_TEMP, the floor, the kind and the arguments
#   env file  a path joins PATH, a result becomes an exported variable, a value
#             with a space survives, a script that adds none leaves nothing
#   failure   a failing script stops the run before the next one, with an
#             empty env file; a missing result is refused
#   refusal   a key with no line is refused before any script runs
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
root="$dir/root"
state="$dir/state"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# mk <path from the root> <key> [<result line>...]: a stub that logs one line
# (key, RUNNER_OS, RUNNER_ARCH, RUNNER_TEMP, INPUTS_FLOOR, INPUTS_KIND and its
# arguments), reads its stdin to the end, writes the result lines, and exits
# with STUB_EXIT, after its results, when STUB_FAIL names its key.
mk() {
  local path="$root/$1" key="$2"
  shift 2
  mkdir -p "$(dirname "$path")"
  {
    echo '#!/usr/bin/env bash'
    echo 'cat > /dev/null'
    echo "echo \"$key os=\$RUNNER_OS arch=\$RUNNER_ARCH temp=\$RUNNER_TEMP floor=\${INPUTS_FLOOR-unset} kind=\${INPUTS_KIND-unset} args=\$*\" >> \"\$CALLS\""
    local line
    for line in "$@"; do
      printf 'printf "%%s\\n" %q >> "$RESULT_FILE"\n' "$line"
    done
    echo "[ \"\${STUB_FAIL:-}\" != $key ] || exit \"\${STUB_EXIT:-3}\""
  } > "$path"
}

mk actions/capabilities/chrome/install_chrome.sh chrome "executable=/opt/chrome/chrome" "driver-dir=/usr/local/bin"
mk actions/capabilities/fvm/fvm.sh fvm-floor "floor-dart=/opt/fvm-cache/versions/3.0.0/bin/dart" "floor-flutter=/opt/fvm-cache/versions/3.0.0/bin/flutter"
mk actions/capabilities/rust/guest_rust.sh rust "path=/opt/rust/bin"
mk actions/capabilities/firefox/install_firefox.sh firefox "executable=/opt/firefox pinned/firefox" "driver-dir=/opt/geckodriver-pinned"
mk tool/ci/apt_install.sh headless-display
mk actions/capabilities/fat-volume/make_volume.sh fat-volume "path=/tmp/mnt"

# run <expected exit> [VAR=value...] -- <keys>: guest_setup.sh with the stubs.
run() {
  local want="$1" got=0
  shift
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  : > "$dir/calls"
  rm -rf "$state"
  env -i PATH="$PATH" CALLS="$dir/calls" LINUX_VM_CI_ROOT="$root" LINUX_VM_GUEST_DIR="$state" \
    ${envs[@]+"${envs[@]}"} bash "$here/guest_setup.sh" "$@" > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

# --- list -------------------------------------------------------------------

env -i PATH="$PATH" LINUX_VM_CI_ROOT="$root" bash "$here/guest_setup.sh" --list > "$dir/out"
[ "$(tr '\n' ' ' < "$dir/out")" = "chrome fvm-floor rust firefox headless-display fat-volume " ] || { cat "$dir/out" >&2; fail "wrong list"; }
ok "--list prints the keys of the table in order"

# --- order ------------------------------------------------------------------

run 0 -- fat-volume headless-display firefox chrome
[ "$(cut -d' ' -f1 "$dir/calls" | tr '\n' ' ')" = "chrome firefox headless-display fat-volume " ] || { cat "$dir/calls" >&2; fail "wrong order"; }
ok "the scripts run in the table's order, whatever the order asked"

run 0 -- firefox
[ "$(wc -l < "$dir/calls" | tr -d ' ')" = 1 ] || { cat "$dir/calls" >&2; fail "a script that was not asked ran"; }
ok "only the asked keys run"

# --- inputs -----------------------------------------------------------------

run 0 ROW_CHROME=true ROW_FIREFOX=126 ROW_FAT_VOLUME=exfat -- chrome firefox headless-display fat-volume
has "$dir/calls" "chrome os=Linux arch=X64 temp=$state/runner-temp floor=unset kind=unset args="
has "$dir/calls" "firefox os=Linux arch=X64 temp=$state/runner-temp floor=126 kind=unset args="
has "$dir/calls" "headless-display os=Linux arch=X64 temp=$state/runner-temp floor=unset kind=unset args=xvfb"
has "$dir/calls" "fat-volume os=Linux arch=X64 temp=$state/runner-temp floor=unset kind=exfat args="
ok "Linux, the guest's temp folder, the floor (not for true), the kind and the arguments reach each script"

# --- the env file -----------------------------------------------------------

run 0 -- chrome firefox headless-display fat-volume
got="$(env -i PATH=/usr/bin:/bin bash -c ". '$state/env.sh'; printf '%s\n%s\n%s\n' \"\$FIREFOX_EXECUTABLE\" \"\$FAT_VOLUME\" \"\$PATH\"")"
[ "$got" = "/opt/firefox pinned/firefox
/tmp/mnt
/opt/geckodriver-pinned:/usr/bin:/bin" ] || { echo "$got" >&2; fail "wrong env file"; }
[ "$(wc -l < "$state/env.sh" | tr -d ' ')" = 3 ] || { cat "$state/env.sh" >&2; fail "the env file has lines nothing asked for"; }
ok "the driver folder joins PATH, the executable and the volume are exported, a space survives, chrome adds nothing"

run 0 -- chrome
[ ! -s "$state/env.sh" ] || { cat "$state/env.sh" >&2; fail "the env file is not empty"; }
ok "a row that asks for chrome alone gets an empty env file"

# --- failure ----------------------------------------------------------------

run 1 STUB_FAIL=firefox -- chrome firefox headless-display fat-volume
has "$dir/out" "guest setup: firefox failed with exit 3"
[ "$(cut -d' ' -f1 "$dir/calls" | tr '\n' ' ')" = "chrome firefox " ] || { cat "$dir/calls" >&2; fail "a script ran after the failure"; }
[ -f "$state/env.sh" ] && [ ! -s "$state/env.sh" ] || fail "the env file is not empty after a failure"
ok "a failing script stops the run before the next one, with an empty env file"

mk actions/capabilities/firefox/install_firefox.sh firefox "executable=/opt/firefox"
run 1 -- firefox
has "$dir/out" "firefox left no driver-dir result"
ok "a result the table names and the script did not write is refused"
mk actions/capabilities/firefox/install_firefox.sh firefox "executable=/opt/firefox pinned/firefox" "driver-dir=/opt/geckodriver-pinned"

# --- refusal ----------------------------------------------------------------

run 1 -- chrome java
has "$dir/out" "java has no line in the guest's table"
[ ! -s "$dir/calls" ] || { cat "$dir/calls" >&2; fail "a script ran before the refusal"; }
ok "a key with no line in the table is refused before any script runs"

got=0
env -i PATH="$PATH" LINUX_VM_CI_ROOT="$root" LINUX_VM_GUEST_DIR="$state" bash "$here/guest_setup.sh" > "$dir/out" 2>&1 || got=$?
[ "$got" = 2 ] || fail "no key did not exit 2"
ok "no key is a usage error"
echo "guest_setup_test: all cases pass"
