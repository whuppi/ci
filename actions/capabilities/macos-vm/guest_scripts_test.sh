#!/usr/bin/env bash
# Tests: guest_quiet.sh guest_install.sh guest_user.sh guest_first.sh guest_arm64_user.sh guest_tools.sh guest_xcode.sh guest_cocoapods.sh
# Proves the scripts that run inside macOS offline. Every program that would change a
# system is a stub that writes down its words, and the test stops when one of them is
# not found first: these scripts erase disks and shut machines down.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" > /dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

mkdir -p "$dir/bin" "$dir/posts" "$dir/home"
stubs="diskutil dscl shutdown chown sysadminctl createhomedir pmset ssh-keygen launchctl sudo softwareupdate xcode-select clang lipo xcodebuild xip curl sleep stat pgrep"
for stub in $stubs; do printf '#!/bin/sh\necho "%s $*" >> "$CALLS"\n' "$stub" > "$dir/bin/$stub"; done
cat > "$dir/bin/curl" <<'STUB'
#!/bin/sh
# A post keeps its text under its name; a download writes its address.
out=""
data=""
while [ $# -gt 0 ]; do
  case "$1" in -o) out="$2" ;; --data-binary) data="$2" ;; http*) last="$1" ;; esac
  shift
done
if [ -n "$out" ]; then
  [ -z "$NO_DOWNLOAD" ] || exit 22
  echo "from $last" > "$out"
else
  # cat reads its input for the name -, as curl does for @-.
  cat "${data#@}" > "$POSTS/${last##*/}"
fi
STUB
cat > "$dir/bin/diskutil" <<'STUB'
#!/bin/sh
echo "diskutil $*" >> "$CALLS"
case "$1 $2" in
  "info $EMPTY_DISK") echo "   Disk Size:   85.9 GB (85899345920 Bytes)" ;;
  "info "*) echo "   Disk Size:   3.2 GB" ;;
  "list "*) echo "   2:  APFS Volume Mac - Data" ;;
esac
STUB
cat > "$dir/bin/softwareupdate" <<'STUB'
#!/bin/sh
[ "$1" != -l ] || printf '%s\n' "$UPDATES"
STUB
printf '#!/bin/sh\nexit "${TOOLS_ARE_THERE:-1}"\n' > "$dir/bin/xcode-select"
printf '#!/bin/sh\necho "$ARCHS"\n' > "$dir/bin/lipo"
printf '#!/bin/sh\necho "${CONSOLE:-}"\n' > "$dir/bin/stat"
printf '#!/bin/sh\n[ -z "${SOUND:-}" ] || echo "$SOUND"\n' > "$dir/bin/pgrep"
cat > "$dir/bin/sudo" <<'STUB'
#!/bin/sh
echo "sudo $*" >> "$CALLS"
case "$*" in *"${SUDO_FAILS:-no such word}"*) exit 1 ;; esac
STUB
printf '#!/bin/sh\necho "dscl $*" >> "$CALLS"\nexit "${NO_USER:-0}"\n' > "$dir/bin/dscl"
chmod +x "$dir"/bin/*
export PATH="$dir/bin:$PATH"
for stub in $stubs; do [ "$(command -v "$stub")" = "$dir/bin/$stub" ] || fail "the stub of $stub is not the one that runs"; done

# run <expected exit> <shell> <script> [VAR=value...] -- [arguments]; the input is the script's.
run() {
  local want="$1" shell="$2" script="$3" got=0 vars=()
  shift 3
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  : > "$dir/calls"
  rm -f "$dir"/posts/*
  env CALLS="$dir/calls" POSTS="$dir/posts" HOME="$dir/home" EMPTY_DISK="" NO_DOWNLOAD="" UPDATES="" ARCHS="" \
    ${vars[@]+"${vars[@]}"} "$shell" "$script" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "$script: exit $got, expected $want"; }
}

# --- the recovery system ---------------------------------------------------

run 0 sh "$here/guest_install.sh" EMPTY_DISK=disk2 --
[ "$(grep -c eraseDisk "$dir/calls")" = 1 ] || fail "not one disk was erased"
has "$dir/calls" "diskutil eraseDisk APFS Mac GPT disk2"
[ -f "$dir/posts/end" ] || fail "the end of the installer was not posted"
ok "only the disk of the wanted size is erased, and the end is posted"
run 1 sh "$here/guest_install.sh" --
hasnt "$dir/calls" "eraseDisk"
[ -f "$dir/posts/nodisk" ] || fail "the missing disk was not posted"
ok "with no such disk nothing is erased"

data="$dir/volumes/Mac - Data"
mkdir -p "$data/private/var/db"
run 0 sh "$here/guest_user.sh" SETUP_VOLUMES="$dir/volumes" --
[ "$(tail -n 1 "$dir/posts/written")" = "done" ] || fail "the last word is not done"
[ -f "$data/private/var/db/.AppleSetupDone" ] || fail "the setup is not marked as done"
has "$data/usr/local/setup/first.sh" "/first.sh"
has "$data/Library/LaunchDaemons/local.setup.first.plist" "/first.plist"
has "$dir/calls" "chown -R 0:0 $data/usr/local/setup"
has "$dir/calls" "shutdown -h now"
ok "the user's setup is written to the data volume, then the machine shuts down"
run 0 sh "$here/guest_user.sh" SETUP_VOLUMES="$dir/volumes" NO_DOWNLOAD=1 --
hasnt "$dir/posts/written" "done"
run 0 sh "$here/guest_user.sh" SETUP_VOLUMES="$dir/no-volumes" --
has "$dir/posts/written" "no data volume"
hasnt "$dir/posts/written" "done"
ok "a file that did not come, or no data volume, never says done"

# --- the first start -------------------------------------------------------

system="$dir/system"
mkdir -p "$system/var/log" "$system/etc/ssh" "$system/Library/LaunchDaemons"
echo "ssh-ed25519 AAAAHOST" > "$system/etc/ssh/ssh_host_ed25519_key.pub"
: > "$system/Library/LaunchDaemons/local.setup.first.plist"
run 0 sh "$here/guest_first.sh" SETUP_ROOT="$system" --
has "$dir/calls" "sysadminctl -addUser runner"
has "$dir/calls" "launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist"
[ "$(cat "$system/etc/sudoers.d/runner")" = "runner ALL=(ALL) NOPASSWD: ALL" ] || fail "runner has no sudo"
has "$dir/posts/hostkey" "AAAAHOST"
[ ! -e "$system/Library/LaunchDaemons/local.setup.first.plist" ] || fail "the job would run at every start"
ok "the first start makes runner, turns ssh on, posts the host key and removes its job"
rm -rf "$system/etc/sudoers.d"
mkdir -p "$system/Users/admin"
ln -s "$system/Users/admin" "$system/Users/runner"
run 0 sh "$here/guest_arm64_user.sh" SETUP_ROOT="$system" --
has "$dir/calls" "sysadminctl -addUser runner"
[ "$(cat "$system/etc/sudoers.d/runner")" = "runner ALL=(ALL) NOPASSWD: ALL" ] || fail "runner has no sudo on arm64"
[ ! -L "$system/Users/runner" ] || fail "runner's home is still a link to admin's"
[ -d "$system/Users/admin" ] || fail "admin's home was removed with the link"
mkdir "$system/Users/runner"
rm -rf "$system/etc/sudoers.d"
run 0 sh "$here/guest_arm64_user.sh" SETUP_ROOT="$system" --
[ -d "$system/Users/runner" ] || fail "a home that is no link was removed"
ok "the arm64 system gets the same user, with a home of its own where the image had a link"
# A user that a cut run left is deleted and made anew; a finished one, and none, are not.
made="$system/private/var/db/.runner-made"
[ -e "$made" ] || fail "a run that ended left no mark"
# again [VAR=value...]: one more run, with the sudoers file that the run before made read
# only taken away first, which root would write over.
again() {
  rm -rf "$system/etc/sudoers.d"
  run 0 sh "$here/guest_arm64_user.sh" SETUP_ROOT="$system" "$@" --
}
again
hasnt "$dir/calls" "sysadminctl -deleteUser"
rm "$made"
again NO_USER=1
hasnt "$dir/calls" "sysadminctl -deleteUser"
rm "$made"
again
[ "$(grep -n -x "sysadminctl -deleteUser runner" "$dir/calls" | cut -d: -f1)" -lt "$(grep -n -F "sysadminctl -addUser runner" "$dir/calls" | cut -d: -f1)" ] ||
  fail "a half made user was not deleted before it was made anew: $(cat "$dir/calls")"
[ -e "$made" ] || fail "the run that made the user anew left no mark"
ok "a user that a cut run left half made is deleted and made anew, and a finished one is left"

run 0 bash "$here/guest_quiet.sh" --
has "$dir/calls" "sudo -n mdutil -a -i off"
has "$dir/calls" "sudo -n softwareupdate --schedule off"
has "$dir/calls" "sudo -n launchctl disable system/org.cirruslabs.tart-guest-daemon"
has "$dir/calls" "sudo -n tmutil disable"
[ "$(grep -c '^sudo' "$dir/calls")" = 4 ] || { cat "$dir/calls" >&2; fail "more than the four was switched off"; }
hasnt "$dir/calls" "STOP"
for owner in admin runner; do
  run 0 bash "$here/guest_quiet.sh" "CONSOLE=$owner" SOUND=343 --
  hasnt "$dir/calls" "STOP"
done
for owner in root _windowserver loginwindow ''; do
  run 0 bash "$here/guest_quiet.sh" "CONSOLE=$owner" SOUND=343 --
  has "$dir/calls" "sudo -n kill -STOP 343"
done
run 0 bash "$here/guest_quiet.sh" CONSOLE=root --
hasnt "$dir/calls" "STOP"
ok "audiomxd is halted only while nobody is logged in at the screen"
run 1 bash "$here/guest_quiet.sh" SUDO_FAILS=mdutil --
has "$dir/out" "could not switch off: Spotlight's index"
has "$dir/out" "switched off: Time Machine"
ok "only the four named services go off, and one that stays on is named while the others go on"

# --- the tools and Xcode ---------------------------------------------------

updates="$(printf '* Label: Command Line Tools for Xcode-16.2\n* Label: macOS Sequoia 15.9\n* Label: Command Line Tools for Xcode-16.4')"
run 0 bash "$here/guest_tools.sh" UPDATES="$updates" TOOLS_ARE_THERE=0 --
hasnt "$dir/calls" "sudo"
ok "tools that are there are left alone"
run 1 bash "$here/guest_tools.sh" UPDATES="* Label: macOS Sequoia 15.9" --
has "$dir/out" "offers no Command Line Tools"
ok "a system that is offered no tools is red"
run 1 bash "$here/guest_tools.sh" UPDATES="$updates" --
has "$dir/calls" "sudo softwareupdate -i Command Line Tools for Xcode-16.4 --verbose"
ok "the last tools offered are installed, and red when they are not there afterwards"

mkdir -p "$dir/app/Xcode.app/Contents/MacOS" "$dir/two/A.app" "$dir/two/B.app"
echo xcode > "$dir/app/Xcode.app/Contents/MacOS/Xcode"
tar -C "$dir/app" -cf "$dir/app.tar" Xcode.app
tar -C "$dir/two" -cf "$dir/two.tar" A.app B.app
run 0 bash "$here/guest_xcode.sh" ARCHS="x86_64 arm64 $(uname -m)" -- 16.4 tar < "$dir/app.tar"
has "$dir/calls" "sudo mv ./Xcode.app /Applications/Xcode_16.4.app"
has "$dir/calls" "sudo xcodebuild -license accept"
has "$dir/calls" "sudo xcodebuild -runFirstLaunch"
ok "an Xcode goes to its place, its licence is accepted and its first launch is done"
run 1 bash "$here/guest_xcode.sh" ARCHS=ppc -- 16.4 tar < "$dir/app.tar"
has "$dir/out" "is built for ppc"
hasnt "$dir/calls" "sudo mv"
ok "an Xcode for another processor is refused, with its processor named"
run 1 bash "$here/guest_xcode.sh" ARCHS="$(uname -m)" -- 16.4 tar < "$dir/two.tar"
has "$dir/out" "not exactly one app"
ok "an archive of two apps is refused"

# --- CocoaPods -------------------------------------------------------------

scripts="$dir/ci/actions/capabilities/macos-vm"
mkdir -p "$scripts" "$dir/ci/tool" "$dir/ruby/portable-ruby/3.4.5/bin"
cp "$here/guest_cocoapods.sh" "$scripts/"
cat > "$dir/ruby/portable-ruby/3.4.5/bin/gem" <<'STUB'
#!/bin/sh
echo "gem $*" >> "$CALLS"
mkdir -p "$GEM_HOME/bin"
printf '#!/bin/sh\necho "the pod of the test"\n' > "$GEM_HOME/bin/pod"
chmod +x "$GEM_HOME/bin/pod"
STUB
chmod +x "$dir/ruby/portable-ruby/3.4.5/bin/gem"
tar -C "$dir/ruby" -czf "$dir/ruby.tar.gz" portable-ruby
cat > "$dir/ci/tool/fetch_verified.sh" <<'STUB'
echo "fetch $1 $2" >> "$CALLS"
[ -z "${FETCH_FAILS:-}" ] || exit 1
cp "$RUBY" "$3"
STUB
run 0 bash "$scripts/guest_cocoapods.sh" RUBY="$dir/ruby.tar.gz" -- "$dir/pods"
has "$dir/calls" "gem install cocoapods --version 1.17.0"
grep -E '^fetch https://github.com/Homebrew/homebrew-portable-ruby/.* [0-9a-f]{64}$' "$dir/calls" > /dev/null || fail "the Ruby was fetched with no sha256"
has "$dir/out" "the pod of the test"
ok "CocoaPods comes at its version, on a Ruby fetched with its sha256"
run 1 bash "$scripts/guest_cocoapods.sh" RUBY="$dir/ruby.tar.gz" FETCH_FAILS=1 -- "$dir/pods2"
hasnt "$dir/calls" "gem "
ok "a Ruby that fails its check installs nothing"
echo "guest_scripts_test: all cases pass"
