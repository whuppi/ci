#!/usr/bin/env bash
# Proves run_in_vm.sh offline. No machine is started: an ssh stub stands in for
# the guest and runs the command line it is given in a local shell (so a word
# that was split or lost its quotes shows in the output), and an rsync stub
# logs its arguments. The state folder holds only an ssh_config file, which
# run_in_vm.sh asks for and the stubs ignore. Covers:
#   words   a word with a space and a semicolon reaches the command as one word
#   exit    the command's exit code comes back
#   order   folders made, synced in, the command run, results copied out
#   results test-results/ copied out also when the command failed, not copied
#           when the guest has none, and a failed copy fails a passing command
#   refusal a missing --sync path, no command, no machine
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/state" "$dir/work" "$dir/src/pkg"
: > "$dir/state/ssh_config"
echo file > "$dir/src/one.txt"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs -----------------------------------------------------------

# ssh -F <config> linux-vm <command line>: the command line is the last word.
# A folder-making line is logged only; "test -d" answers by GUEST_RESULTS; any
# other line is the user's command and runs here.
cat > "$dir/bin/ssh" <<'STUB'
#!/usr/bin/env bash
line="${*: -1}"
echo "ssh $line" >> "$CALLS"
case "$line" in
  "sudo mkdir -p"*) exit 0 ;;
  "test -d"*) [ -n "${GUEST_RESULTS:-}" ] && exit 0 || exit 1 ;;
  "tar -C"*)
    # The guest's test-results, as it hands them back.
    [ -z "${TAR_FAIL:-}" ] || exit 23
    guest="$(dirname "$CALLS")/guest-results"
    mkdir -p "$guest" && echo passed > "$guest/report.json"
    tar -C "$guest" -cf - . ;;
  *) bash -c "$line" ;;
esac
STUB
cat > "$dir/bin/rsync" <<'STUB'
#!/usr/bin/env bash
echo "rsync $*" >> "$CALLS"
if [ -n "${RSYNC_FAIL_OUT:-}" ]; then
  for a in "$@"; do case "$a" in linux-vm:*) exit 23 ;; esac; done
fi
STUB
chmod +x "$dir"/bin/*

# --- running the script --------------------------------------------------

# run <expected exit> [VAR=value...] -- <vm_run arguments>: runs run_in_vm.sh from
# $dir/work. Output in $dir/out, the calls in $dir/calls.
run() {
  local want="$1" got=0
  shift
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  : > "$dir/calls"; : > "$dir/out"
  ( cd "$dir/work" && env CALLS="$dir/calls" PATH="$dir/bin:$PATH" LINUX_VM_DIR="$dir/state" \
      ${envs[@]+"${envs[@]}"} bash "$here/run_in_vm.sh" "$@" ) > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
line_of() { grep -n -F -- "$2" "$1" | sed -n 1p | cut -d: -f1; }

# --- words and exit code -------------------------------------------------

run 0 -- -- printf '[%s]\n' 'one word; echo SPLIT' '$HOME' "it's" '*'
has "$dir/out" "[one word; echo SPLIT]"
has "$dir/out" '[$HOME]'
has "$dir/out" "[it's]"
has "$dir/out" '[*]'
hasnt "$dir/out" "[SPLIT]"
ok "words with a space, a semicolon, a dollar, a quote and a star reach the command unsplit"
run 0 -- -- pwd
has "$dir/out" "$(cd "$dir/work" && pwd)"
ok "the command runs in the host's current folder"
run 7 -- -- sh -c 'exit 7'
ok "the command's exit code comes back"

# --- order and the copies ------------------------------------------------

run 0 GUEST_RESULTS=1 -- --sync "$dir/src/pkg" --sync "$dir/src/one.txt" -- true
a="$(line_of "$dir/calls" "ssh sudo mkdir -p -- $dir/src/pkg")"
b="$(line_of "$dir/calls" "rsync -a -s")"
c="$(line_of "$dir/calls" "ssh cd ")"
d="$(line_of "$dir/calls" "ssh test -d")"
e="$(line_of "$dir/calls" "ssh tar -C")"
[ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ -n "$d" ] && [ -n "$e" ] || { cat "$dir/calls" >&2; fail "a step is missing"; }
[ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && [ "$c" -lt "$d" ] && [ "$d" -lt "$e" ] || { cat "$dir/calls" >&2; fail "wrong order: $a $b $c $d $e"; }
ok "folder made, synced in, command run, results checked, results copied out: in that order"
has "$dir/calls" "ssh sudo mkdir -p -- $dir/src/pkg && sudo chown runner:runner -- $dir/src/pkg"
has "$dir/calls" "rsync -a -s -e ssh -F $dir/state/ssh_config --exclude=.git --exclude=.dart_tool $dir/src/pkg/ linux-vm:$dir/src/pkg/"
ok "a folder is made, owned by runner and copied to the same path, without .git and .dart_tool"
has "$dir/calls" "ssh sudo mkdir -p -- $dir/src && sudo chown runner:runner -- $dir/src"
has "$dir/calls" "rsync -a -s -e ssh -F $dir/state/ssh_config $dir/src/one.txt linux-vm:$dir/src/one.txt"
ok "a file goes to the same path, its folder made and owned by runner"
w="$(cd "$dir/work" && pwd)"
has "$dir/calls" "ssh tar -C $w/test-results -cf - ."
[ "$(cat "$dir/work/test-results/report.json")" = passed ] || fail "the guest's report was not placed on the host"
ok "the guest's test-results/ is copied back into the current folder"
rm -rf "$dir/work/test-results"

run 0 -- --sync-all "$dir/src/pkg" --sync "$dir/src/pkg" -- true
has "$dir/calls" "rsync -a -s -e ssh -F $dir/state/ssh_config $dir/src/pkg/ linux-vm:$dir/src/pkg/"
has "$dir/calls" "rsync -a -s -e ssh -F $dir/state/ssh_config --exclude=.git --exclude=.dart_tool $dir/src/pkg/ linux-vm:$dir/src/pkg/"
ok "--sync-all leaves nothing out and a --sync after it still leaves .git and .dart_tool out"
run 0 -- --sync-all "$dir/src/one.txt" -- true
has "$dir/calls" "rsync -a -s -e ssh -F $dir/state/ssh_config $dir/src/one.txt linux-vm:$dir/src/one.txt"
ok "--sync-all of a file goes to the same path"
run 1 -- --sync-all "$dir/src/missing" -- true
has "$dir/out" "no such file or folder"
run 2 -- --sync-all
ok "--sync-all without a path, or with a missing one, is refused"

run 3 GUEST_RESULTS=1 -- -- sh -c 'exit 3'
has "$dir/calls" "ssh tar -C $w/test-results -cf - ."
ok "test-results/ is copied out also when the command failed, and its exit code is kept"
rm -rf "$dir/work/test-results"

run 0 -- --sync "$dir/src/pkg" -- true
hasnt "$dir/calls" "ssh tar -C"
ok "nothing is copied out when the guest has no test-results/"

run 1 TAR_FAIL=1 GUEST_RESULTS=1 -- -- true
has "$dir/out" "could not copy test-results/ back"
run 5 TAR_FAIL=1 GUEST_RESULTS=1 -- -- sh -c 'exit 5'
ok "a failed copy out fails a passing command and never hides a failing one"
rm -rf "$dir/work/test-results"

# --- refusals ------------------------------------------------------------

run 1 -- --sync "$dir/src/missing" -- true
has "$dir/out" "no such file or folder"
hasnt "$dir/calls" "cd "
ok "a --sync path that does not exist stops before the command"
run 2 -- --sync "$dir/src/pkg" --
ok "no command is a usage error"
run 2 -- true
ok "a command without -- is a usage error"
rm "$dir/state/ssh_config"
run 1 -- -- true
has "$dir/out" "run boot_vm.sh first"
ok "no machine in the state folder is refused"
echo "run_in_vm_test: all cases pass"
