#!/usr/bin/env bash
# Proves make_volume.sh offline, for each system. Nothing is formatted or mounted: a
# stub on PATH stands in for each command that would (truncate, mkfs.vfat,
# mkfs.exfat, mount, hdiutil, diskpart, cygpath) and for the package install
# and the command that runs as root; each logs its call to one order log.
# make_volume.sh's folders point inside a temporary folder through its own overrides.
# Covers:
#   Linux    the package for each kind, the format command and its switches,
#            the mount with the user's uid and gid, in that order
#   macOS    hdiutil create then attach, with the file system of each kind
#   Windows  the diskpart script's lines for each kind, run once
#   all      the result file, the stdout line, a file written and read back;
#            an unknown kind, an unknown system and a bad size refused; a
#            failed format stops before the mount; a volume that takes no
#            write fails
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

dir=$(mktemp -d)
chmod -R u+rwx "$dir" 2>/dev/null || true
trap 'chmod -R u+rwx "$dir" 2>/dev/null || true; rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs ------------------------------------------------------------

# Each stub logs its name and arguments to $ORDER_LOG and exits 1 when
# $FAIL_CMD names it.
make_stub() { # make_stub <name> [extra shell lines]
  {
    echo '#!/usr/bin/env bash'
    echo "echo \"$1 \$*\" >> \"\$ORDER_LOG\""
    echo "[ \"\${FAIL_CMD:-}\" != \"$1\" ] || { echo \"$1 failed\" >&2; exit 1; }"
    if [ -n "${2:-}" ]; then echo "$2"; fi
  } > "$dir/bin/$1"
  chmod +x "$dir/bin/$1"
}
make_stub truncate 'for last; do :; done; : > "$last"'
make_stub mkfs.vfat
make_stub mkfs.exfat
# mount: with MOUNT_RO set, the mounted folder takes no write.
make_stub mount 'for last; do :; done; [ -z "${MOUNT_RO:-}" ] || chmod 555 "$last"'
make_stub mount.exfat-fuse 'for last; do :; done; [ -z "${MOUNT_RO:-}" ] || chmod 555 "$last"'
make_stub modprobe
make_stub losetup 'echo /dev/loop7'
make_stub hdiutil
make_stub diskpart
printf '#!/usr/bin/env bash\n[ "$1" = -w ] || [ "$1" = -u ] && shift\nprintf "%%s\\n" "$1"\n' > "$dir/bin/cygpath"
chmod +x "$dir/bin/cygpath"
cat > "$dir/apt.sh" <<'STUB'
#!/usr/bin/env bash
echo "apt $*" >> "$ORDER_LOG"
STUB
cat > "$dir/asroot.sh" <<'STUB'
#!/usr/bin/env bash
echo "root $*" >> "$ORDER_LOG"
exec "$@"
STUB
chmod +x "$dir/apt.sh" "$dir/asroot.sh"

# --- running the script ----------------------------------------------------

# run <expected exit> <system> [VAR=value...]: runs make_volume.sh in a state folder
# of its own ($s, set by the caller); output in $dir/out, the order log in
# $dir/order, the result file in $dir/result.
run() {
  local want="$1" os="$2" got=0
  shift 2
  : > "$dir/order"; : > "$dir/out"; : > "$dir/result"
  env RUNNER_OS="$os" INPUTS_KIND=fat RESULT_FILE="$dir/result" ORDER_LOG="$dir/order" \
    FAT_VOLUME_STATE="$s/state" FAT_VOLUME_AS_ROOT="$dir/asroot.sh" FAT_VOLUME_APT_INSTALL="$dir/apt.sh" \
    PATH="$dir/bin:$PATH" "$@" \
    bash "$here/make_volume.sh" > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$os: exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
# line_of <file> <text>: the number of the first line that holds the text.
line_of() { grep -nF -- "$2" "$1" | sed -n 1p | cut -d: -f1; }
before() { # before <file> <first text> <second text>
  local a b
  a=$(line_of "$1" "$2"); b=$(line_of "$1" "$3")
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || { cat "$1" >&2; fail "$1: \"$2\" is not before \"$3\""; }
}
result_ok() { # result_ok <expected path>
  has "$dir/result" "path=$1"
  has "$dir/out" "path=$1"
  [ "$(wc -l < "$dir/result" | tr -d ' ')" = 1 ] || fail "the result file has more than the one line"
}

# --- Linux -------------------------------------------------------------------

s="$dir/linux-fat"; mkdir -p "$s"
run 0 Linux
has "$dir/order" "apt dosfstools"
has "$dir/order" "truncate -s 256M $s/state/volume.img"
has "$dir/order" "mkfs.vfat -F 32 $s/state/volume.img"
hasnt "$dir/order" "mkfs.exfat"
before "$dir/order" "apt dosfstools" "mkfs.vfat"
before "$dir/order" "mkfs.vfat" "mount"
has "$dir/order" "root mount -o loop,uid=$(id -u),gid=$(id -g) $s/state/volume.img $s/state/mnt"
ok "Linux fat: dosfstools, a 256 MB image, mkfs.vfat -F 32, then a loop mount for the user"
result_ok "$s/state/mnt"
[ ! -e "$s/state/mnt/whuppi-fat-volume-check" ] || fail "Linux: the check file was left in the volume"
ok "Linux fat: the result file and stdout hold the mounted folder, and a file was written and read back"

s="$dir/linux-exfat"; mkdir -p "$s"
run 0 Linux INPUTS_KIND=exfat INPUTS_SIZE_MB=64
has "$dir/order" "apt exfatprogs"
has "$dir/order" "truncate -s 64M $s/state/volume.img"
has "$dir/order" "mkfs.exfat $s/state/volume.img"
hasnt "$dir/order" "mkfs.vfat"
before "$dir/order" "mkfs.exfat" "mount"
result_ok "$s/state/mnt"
ok "Linux exfat: exfatprogs, the size from INPUTS_SIZE_MB, mkfs.exfat, then the mount"

s="$dir/linux-exfat-fuse"; mkdir -p "$s"
run 0 Linux INPUTS_KIND=exfat FAT_VOLUME_NO_EXFAT=true
has "$dir/order" "apt exfat-fuse exfat-utils"
has "$dir/order" "losetup --find --show $s/state/volume.img"
has "$dir/order" "mount.exfat-fuse -o uid=$(id -u),gid=$(id -g) /dev/loop7 $s/state/mnt"
before "$dir/order" "losetup" "mount.exfat-fuse"
has "$dir/out" "fat-volume: mounted with fuse exFAT driver"
ok "Linux exfat without a kernel driver: the FUSE packages, a loop device, then the FUSE mount of that device"

s="$dir/linux-badformat"; mkdir -p "$s"
run 1 Linux FAIL_CMD=mkfs.vfat
hasnt "$dir/order" "mount"
[ ! -s "$dir/result" ] || fail "Linux: a result file after a failed format"
ok "Linux: a failed format stops the script before the mount, with no result"

s="$dir/linux-ro"; mkdir -p "$s"
run 1 Linux MOUNT_RO=1
has "$dir/out" "::error::fat-volume: cannot write to $s/state/mnt"
[ ! -s "$dir/result" ] || fail "Linux: a result file for a volume that takes no write"
chmod -R u+rwx "$s"
ok "Linux: a volume that takes no write fails, with no result"

# --- macOS -------------------------------------------------------------------

s="$dir/mac-fat"; mkdir -p "$s"
run 0 macOS
has "$dir/order" "hdiutil create -size 256m -fs MS-DOS FAT32 -volname WHUPPIVOL $s/state/volume.dmg"
has "$dir/order" "hdiutil attach -nobrowse -mountpoint $s/state/mnt $s/state/volume.dmg"
before "$dir/order" "hdiutil create" "hdiutil attach"
hasnt "$dir/order" "root"
result_ok "$s/state/mnt"
ok "macOS fat: hdiutil create with MS-DOS FAT32, then attach on a mount point in the state folder"

s="$dir/mac-exfat"; mkdir -p "$s"
run 0 macOS INPUTS_KIND=exfat INPUTS_SIZE_MB=128
has "$dir/order" "hdiutil create -size 128m -fs ExFAT -volname WHUPPIVOL $s/state/volume.dmg"
before "$dir/order" "hdiutil create" "hdiutil attach"
result_ok "$s/state/mnt"
ok "macOS exfat: hdiutil create with ExFAT and the given size"

s="$dir/mac-badformat"; mkdir -p "$s"
run 1 macOS FAIL_CMD=hdiutil
hasnt "$dir/order" "hdiutil attach"
[ ! -s "$dir/result" ] || fail "macOS: a result file after a failed format"
ok "macOS: a failed create stops the script before the attach, with no result"

# --- Windows -----------------------------------------------------------------

s="$dir/win-fat"; mkdir -p "$s"
run 0 Windows
script="$s/state/diskpart.txt"
has "$dir/order" "diskpart /s $script"
[ "$(grep -c '^diskpart' "$dir/order")" = 1 ] || fail "Windows: diskpart was not run exactly once"
has "$script" "create vdisk file=\"$s/state\\volume.vhd\" maximum=256 type=expandable"
before "$script" "create vdisk" "attach vdisk"
before "$script" "attach vdisk" "create partition primary"
before "$script" "create partition primary" "format fs=fat32 quick"
before "$script" "format fs=fat32 quick" "assign mount=\"$s/state/mnt\""
hasnt "$script" "exfat"
result_ok "$s/state/mnt"
ok "Windows fat: one diskpart run of create vdisk, attach, partition, format fat32, assign mount"

s="$dir/win-exfat"; mkdir -p "$s"
run 0 Windows INPUTS_KIND=exfat INPUTS_SIZE_MB=100
script="$s/state/diskpart.txt"
has "$script" "maximum=100 type=expandable"
has "$script" "format fs=exfat quick"
hasnt "$script" "fat32"
ok "Windows exfat: format fs=exfat and the given size"

s="$dir/win-bad"; mkdir -p "$s"
run 1 Windows FAIL_CMD=diskpart
[ ! -s "$dir/result" ] || fail "Windows: a result file after a failed diskpart"
ok "Windows: a failed diskpart stops the script with no result"

# --- every system ------------------------------------------------------------

s="$dir/other"; mkdir -p "$s"
run 1 Linux INPUTS_KIND=ntfs
has "$dir/out" "::error::fat-volume: kind must be fat or exfat, not \"ntfs\""
run 1 Linux INPUTS_KIND=
has "$dir/out" "kind must be fat or exfat"
[ ! -s "$dir/order" ] || fail "a refused kind ran a command"
ok "a kind other than fat or exfat exits 1 before any command"
run 1 Plan9
has "$dir/out" "::error::fat-volume: Unsupported OS: Plan9"
[ ! -s "$dir/order" ] || fail "an unsupported system ran a command"
ok "an unsupported RUNNER_OS exits 1 before any command"
run 1 Linux INPUTS_SIZE_MB=12x
has "$dir/out" "size-mb must be a whole number of MB"
[ ! -s "$dir/order" ] || fail "a bad size ran a command"
ok "a size that is not a whole number exits 1 before any command"
echo "make_volume_test: all cases pass"
