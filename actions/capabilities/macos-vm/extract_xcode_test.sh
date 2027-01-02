#!/usr/bin/env bash
# Proves extract_xcode.sh offline: the pull, the volume and the module's build are stubs,
# and sudo is a stub whose mount shows a data volume on one partition and volume alone.
# The right Xcode is found there and written as an archive; another version, and a disk
# with no Xcode, are refused. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

scripts="$dir/ci/actions/capabilities/macos-vm"
mkdir -p "$scripts" "$dir/ci/tool/ci" "$dir/bin"
cp "$here/extract_xcode.sh" "$here/macos_vm_lib.sh" "$here/macos_vm_limits.sh" "$here/vm_start.sh" "$scripts/"
cp "$root/tool/ci/capability_lib.sh" "$root/tool/ci/wait_lib.sh" "$root/tool/ci/guard_lib.sh" "$dir/ci/tool/ci/"
for stub in ../../../tool/ci/apt_install.sh mount_volume.sh pull_tart_image.sh; do
  printf 'echo "%s $*" >> "$CALLS"\n' "${stub##*/}" > "$scripts/$stub"
done
for stub in git make lsblk; do printf '#!/usr/bin/env bash\n[ "$1" != init ] || mkdir -p "$3"\n' > "$dir/bin/$stub"; done
cat > "$dir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
echo "sudo $*" >> "$CALLS"
case "$1" in
  losetup) if [ "$2" = --find ]; then : > "$LOOP"p1; : > "$LOOP"p2; echo "$LOOP"; fi ;;
  mount)
    # mount -t apfs -o ro,vol=<n> <partition> <folder>
    [ "${6##*loop}" = p2 ] || exit 32
    case "$5" in
      ro,vol=0) mkdir -p "$7/Applications" ;;
      ro,vol=3) if [ -d "$VOLUME" ]; then cp -R "$VOLUME/." "$7/"; else exit 32; fi ;;
      *) exit 32 ;;
    esac ;;
  umount) rm -rf "${2:?}"; mkdir -p "$2" ;;
  tar)
    # GNU tar's words for extended attributes are unknown to a Mac's.
    words=()
    for word; do case "$word" in --xattrs*) ;; *) words+=("$word") ;; esac; done
    exec "${words[@]}" ;;
  find | python3 | cp | chown) exec "$@" ;;
esac
STUB
chmod +x "$dir"/bin/*

# run <expected exit> [VAR=value...]
run() {
  local want="$1" got=0
  shift
  rm -rf "$dir/work" "$dir/out-folder"
  : > "$dir/calls"
  env -u RUNNER_ENVIRONMENT PATH="$dir/bin:$PATH" CALLS="$dir/calls" LOOP="$dir/loop" VOLUME="$dir/volume" "$@" \
    bash "$scripts/extract_xcode.sh" "$dir/work" "$dir/out-folder" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want"; }
}
xcode() { # xcode <app> <version>
  mkdir -p "$dir/volume/Applications/$1/Contents/MacOS"
  python3 -c 'import plistlib, sys; plistlib.dump({"CFBundleShortVersionString": sys.argv[2]}, open(sys.argv[1], "wb"))' \
    "$dir/volume/Applications/$1/Contents/Info.plist" "$2"
  echo "Xcode $2" > "$dir/volume/Applications/$1/Contents/MacOS/Xcode"
  ln -sf MacOS/Xcode "$dir/volume/Applications/$1/Contents/link"
}

run 1
has "$dir/out" "no volume of macos-sequoia-xcode:16.4 holds an Xcode"
has "$dir/calls" "sudo losetup -d $dir/loop"
ok "a disk with no Xcode is red, and the loop device is given back"

xcode Xcode_26.app 26.3
run 1
has "$dir/out" "holds no Xcode 16.4"
[ -z "$(ls "$dir/out-folder")" ] || fail "an archive of another version was written"
ok "another version is refused"

xcode Xcode.app 16.4
run 0
has "$dir/calls" "pull_tart_image.sh macos-sequoia-xcode:16.4"
has "$dir/out" "loopp2, volume 3"
has "$dir/out" "::warning::macos-vm: macos-sequoia-xcode:16.4 holds no simulator runtime"
[ "$(ls "$dir/out-folder")" = Xcode_16.4.tar.zst ] || fail "wrong files in the output folder"
mkdir -p "$dir/unpacked"
zstd -q -d -c "$dir/out-folder/Xcode_16.4.tar.zst" | tar -xf - -C "$dir/unpacked"
[ "$(ls "$dir/unpacked")" = Xcode.app ] || fail "the archive holds more than the one app"
[ "$(cat "$dir/unpacked/Xcode.app/Contents/link")" = "Xcode 16.4" ] || fail "the app or its link did not come through"
ok "the Xcode of the tag's version is found on its volume and written with its links"

mkdir -p "$dir/volume/Library/Developer/CoreSimulator/Images"
echo runtime > "$dir/volume/Library/Developer/CoreSimulator/Images/A.dmg"
run 0
[ "$(cat "$dir/out-folder/Simulator_A.dmg")" = runtime ] || fail "the simulator runtime did not come along"
ok "a simulator runtime of the image comes along"
echo "extract_xcode_test: all cases pass"
