#!/usr/bin/env bash
# Proves run_row_in_vm.sh offline. No machine is started: LINUX_VM_RUN names a stub
# that logs each call's words, one call per line, joined with a space, and
# exits with the code STUB_EXIT names on the call that syncs. Covers:
#   order     packages first, then one call that syncs and runs
#   packages  the row's words reach apt-get; a word that is not a package name
#             is refused before any call
#   syncs     each path goes with the right flag; an absent pub cache and an
#             empty env file are left out; the sync happens once
#   command   the environment and the script of the command
#   exit      the command's exit code comes back; no target is refused
#   guest     a row that asks for a browser, a display or a FAT volume: the
#             repository folder is synced, guest_setup.sh runs first and stops
#             the run when it fails, the command sources its env file and
#             runs under xvfb-run for a display; any other row is unchanged
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

dir=$(mktemp -d)
# A target ended at its limit shuts simulators down on a runner: no test reaches
# this machine's own.
mkdir -p "$dir/noxcrun"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/noxcrun/xcrun"
chmod +x "$dir/noxcrun/xcrun"
export PATH="$dir/noxcrun:$PATH"
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/work" "$dir/fvm" "$dir/cache" "$dir/pub"
: > "$dir/run.sh"
: > "$dir/args.txt"
# setup's start clock, as the env file of actions/row-setup holds it: the row's time counts from it.
setup_env() { printf 'export SETUP_START_CLOCK=%s\n' "$(perl -MTime::HiRes=time -e 'printf "%.3f\n", time')" > "$dir/env.sh"; }
setup_env

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/stub.sh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in *"run.sh probe"*) [ -n "${STUB_HANG:-}" ] && sleep 30 ;; esac
case "$*" in *--sync-all*) exit "${STUB_EXIT:-0}" ;; esac
STUB

# run <expected exit> [VAR=value...] -- <row_run arguments>: runs run_row_in_vm.sh
# from $dir/work. The calls are in $dir/calls, the output in $dir/out.
run() {
  local want="$1" got=0
  shift
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  : > "$dir/calls"; : > "$dir/out"
  ( cd "$dir/work" && env -i PATH="$PATH" HOME="$dir/nohome" CALLS="$dir/calls" LINUX_VM_RUN="$dir/stub.sh" \
      LINUX_VM_DIR="$dir/state" ARGS_FILE="$dir/args.txt" RUN_SCRIPT="$dir/run.sh" INPUTS_ENV_FILE="$dir/env.sh" \
      FVM_DIR="$dir/fvm" FVM_CACHE_PATH="$dir/cache" PUB_CACHE="$dir/pub" ROW_TIMEOUT=5 ROW_RUN_RESERVE_LIMIT=0 \
      ${envs[@]+"${envs[@]}"} bash "$here/run_row_in_vm.sh" "$@" ) > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
line_of() { grep -n -F -- "$2" "$1" | sed -n 1p | cut -d: -f1; }

w="$(cd "$dir/work" && pwd -P)"
ci="$(cd "$here/../../.." && pwd)"

# --- order and the packages ----------------------------------------------

run 0 ROW_LINUX_PACKAGES="libfoo-dev  libbar1.2 g++" -- probe
[ "$(wc -l < "$dir/calls" | tr -d ' ')" = 3 ] || { cat "$dir/calls" >&2; fail "not three calls"; }
a="$(line_of "$dir/calls" "-- sudo apt-get update")"
b="$(line_of "$dir/calls" "apt-get install")"
c="$(line_of "$dir/calls" "--sync-all")"
[ "$a" = 1 ] && [ "$b" = 2 ] && [ "$c" = 3 ] || { cat "$dir/calls" >&2; fail "wrong order: $a $b $c"; }
ok "update, install, then the one call that syncs and runs: in that order"
has "$dir/calls" "-- sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends make git unzip xz-utils curl ca-certificates libfoo-dev libbar1.2 g++"
ok "the base packages and the row's words reach apt-get install"
[ "$(grep -c -F -e '--sync' "$dir/calls" | tr -d ' ')" = 1 ] || fail "the sync is not in one call"
ok "the sync happens once"

run 0 ROW_LINUX_PACKAGES= -- probe
has "$dir/calls" "ca-certificates"
hasnt "$dir/calls" "libfoo"
[ "$(sed -n 2p "$dir/calls")" = "-- sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends make git unzip xz-utils curl ca-certificates" ] || fail "empty packages: wrong install line"
ok "no row packages: the base packages only"

for bad in 'Foo' 'foo;ls' '-foo' 'a$(b)' '*' 'foo_bar'; do
  run 1 ROW_LINUX_PACKAGES="libok $bad" -- probe
  has "$dir/out" "is not a package name"
  [ ! -s "$dir/calls" ] || { cat "$dir/calls" >&2; fail "a call ran before refusing: $bad"; }
done
ok "a word that is not a package name is refused before any call"

# --- the syncs -----------------------------------------------------------

run 0 -- probe
last="$(sed -n 3p "$dir/calls")"
want="--sync-all $w --sync-all $dir/fvm --sync-all $dir/cache --sync-all $dir/pub --sync-all $ci --sync $dir/run.sh --sync $dir/args.txt --sync $dir/env.sh -- env"
case "$last" in "$want "*) ;; *) echo "$last" >&2; echo "$want" >&2; fail "wrong syncs" ;; esac
ok "the folder, fvm, the SDK cache, the pub cache and the action's ci tree go with --sync-all; the script, args and env file with --sync"

run 0 PUB_CACHE="$dir/nopub" -- probe
last="$(sed -n 3p "$dir/calls")"
want="--sync-all $w --sync-all $dir/fvm --sync-all $dir/cache --sync-all $ci --sync $dir/run.sh --sync $dir/args.txt --sync $dir/env.sh -- env"
case "$last" in "$want "*) ;; *) echo "$last" >&2; echo "$want" >&2; fail "wrong syncs without the optional pub cache" ;; esac
ok "an absent pub cache is left out"

case "$last" in *" CI_TOOL_ROOT=$ci "*) ;; *) echo "$last" >&2; fail "the command does not set CI_TOOL_ROOT to the ci tree's path in the guest" ;; esac
ok "the command sets CI_TOOL_ROOT to the ci tree at its own path"

# A command that never ends: a row of 0.02 minutes, from a clock taken now. It comes
# before the refusal below, so a plain branch with no bound fails here and not there.
setup_env
run 124 ROW_TIMEOUT=0.02 STUB_HANG=1 -- probe
has "$dir/out" "row make probe: '"
has "$dir/out" "did not end in"
ok "a command that never ends is ended with 124 and a line naming the target"
setup_env

run 1 INPUTS_ENV_FILE= -- probe
has "$dir/out" "setup's start clock is not in the run's env file"
[ "$(wc -l < "$dir/calls" | tr -d ' ')" = 2 ] || { cat "$dir/calls" >&2; fail "the command was synced with no start clock"; }
ok "no env file: refused before the command is synced, since it has no start to count from"

# --- the command ---------------------------------------------------------

run 0 -- probe
last="$(sed -n 3p "$dir/calls")"
want="-- env PATH=$dir/fvm:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin FVM_CACHE_PATH=$dir/cache PUB_CACHE=$dir/pub CI_TOOL_ROOT=$ci CI=true GITHUB_ACTIONS=true bash $dir/run.sh probe"
case "$last" in *"$want") ;; *) echo "$last" >&2; echo "$want" >&2; fail "wrong command" ;; esac
ok "the command sets PATH, the two caches, CI and GITHUB_ACTIONS, and runs the script with the target"

run 0 FVM_DIR= RUN_SCRIPT= PUB_CACHE= -- probe
last="$(sed -n 3p "$dir/calls")"
case "$last" in *"PATH=/opt/fvm:"*"bash /tmp/make-run.sh probe") ;; *) echo "$last" >&2; fail "wrong defaults" ;; esac
case "$last" in *"PUB_CACHE=$dir/nohome/.pub-cache "*) ;; *) echo "$last" >&2; fail "wrong pub cache default" ;; esac
ok "defaults: /opt/fvm, /tmp/make-run.sh and \$HOME/.pub-cache"

# --- the exit code -------------------------------------------------------

run 7 STUB_EXIT=7 -- probe
[ "$(wc -l < "$dir/calls" | tr -d ' ')" = 3 ] || fail "the packages were not installed before the failing command"
ok "the command's exit code comes back"
run 1 -- 
[ ! -s "$dir/calls" ] || fail "a call ran without a make target"
ok "no make target is refused before any call"
# --- the capabilities that run in the guest --------------------------------

setup="$ci/actions/capabilities/linux-vm/guest_setup.sh"

run 0 ROW_FIREFOX=126 ROW_FAT_VOLUME=fat ROW_CHROME=false -- probe
[ "$(wc -l < "$dir/calls" | tr -d ' ')" = 4 ] || { cat "$dir/calls" >&2; fail "not four calls"; }
third="$(sed -n 3p "$dir/calls")"
case "$third" in "--sync-all $w --sync-all $dir/fvm --sync-all $dir/cache --sync-all $dir/pub --sync-all $ci --sync $dir/run.sh --sync $dir/args.txt --sync $dir/env.sh -- env "*) ;; *) echo "$third" >&2; fail "wrong syncs of the guest call" ;; esac
case "$third" in *" LINUX_VM_GUEST_DIR=/tmp/linux-vm-guest ROW_FIREFOX=126 ROW_FAT_VOLUME=fat bash $setup firefox fat-volume") ;; *) echo "$third" >&2; fail "wrong guest setup command" ;; esac
ok "the repository folder goes with the sync, and guest_setup.sh gets the asked keys and their values (false is not asked)"

fourth="$(sed -n 4p "$dir/calls")"
case "$fourth" in "-- env PATH=$dir/fvm:"*" CI_TOOL_ROOT=$ci CI=true GITHUB_ACTIONS=true bash -c . \"\$0\"; exec bash \"\$@\" /tmp/linux-vm-guest/env.sh $dir/run.sh probe") ;; *) echo "$fourth" >&2; fail "wrong command after the setup" ;; esac
case "$fourth" in *--sync*) fail "the command syncs again" ;; esac
ok "the command syncs nothing, sources the guest env file, then runs the script with the target"

run 0 ROW_HEADLESS_DISPLAY=true LINUX_VM_GUEST_DIR=/var/g -- probe
fourth="$(sed -n 4p "$dir/calls")"
case "$fourth" in *"GITHUB_ACTIONS=true xvfb-run bash -c "*"/var/g/env.sh $dir/run.sh probe") ;; *) echo "$fourth" >&2; fail "no xvfb-run" ;; esac
ok "headless-display puts xvfb-run first, and the guest folder can be set"

run 0 ROW_FIREFOX=true -- probe
case "$(sed -n 4p "$dir/calls")" in *xvfb-run*) fail "xvfb-run without headless-display" ;; esac
ok "no xvfb-run without headless-display"

run 5 ROW_CHROME=true STUB_EXIT=5 -- probe
[ "$(wc -l < "$dir/calls" | tr -d ' ')" = 3 ] || { cat "$dir/calls" >&2; fail "the command ran after a failing setup"; }
ok "a failing guest setup ends the run before the command, with its exit code"

run 0 ROW_JAVA=true -- probe
[ "$(wc -l < "$dir/calls" | tr -d ' ')" = 3 ] || { cat "$dir/calls" >&2; fail "keys of the host path made a guest call"; }
[ "$(sed -n 3p "$dir/calls" | grep -o -- '--sync-all ' | wc -l | tr -d ' ')" = 5 ] || { sed -n 3p "$dir/calls" >&2; fail "a key that is not a guest capability changed the syncs"; }
ok "a key that is not a guest capability makes no guest call"
run 0 ROW_RUST=1 -- probe
[ "$(wc -l < "$dir/calls" | tr -d ' ')" = 4 ] || { cat "$dir/calls" >&2; fail "the guest Rust capability was not run"; }
case "$(sed -n 3p "$dir/calls")" in *"bash $setup rust"*) ;; *) cat "$dir/calls" >&2; fail "Rust did not reach guest_setup.sh" ;; esac
ok "Rust is a guest capability and reaches guest_setup.sh"
echo "run_row_in_vm_test: all cases pass"
