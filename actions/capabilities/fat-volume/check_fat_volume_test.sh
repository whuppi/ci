#!/usr/bin/env bash
# Proves check_fat_volume.sh offline, with stubs for what each system names a file system with.
#
# The check decides two things: the folder takes a file and gives it back, and
# the file system the system reports is the kind asked for. Covers, on each of
# the three systems, the kind asked for passing and the other kind failing with
# what was wanted and what was found; a folder that takes no write; a missing
# FAT_VOLUME_PATH; a FAT_KIND that is neither; and fat as the kind when none is asked.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'chmod -R u+w "$dir"; rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/vol"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The stubs answer with $STUB_FS, the name each system would give the file system.
# findmnt says fuseblk for a FUSE mount when STUB_FUSE is set, and blkid then
# names the file system on the mounted device.
printf '#!/usr/bin/env bash\nif [ -n "${STUB_FUSE:-}" ]; then case "$*" in *FSTYPE*) echo fuseblk ;; *SOURCE*) echo /dev/loop7 ;; esac; else echo "$STUB_FS"; fi\n' > "$dir/bin/findmnt"
printf '#!/usr/bin/env bash\n[ "$*" = "-o value -s TYPE /dev/loop7" ] && echo "$STUB_FS"\n' > "$dir/bin/blkid"
printf '#!/usr/bin/env bash\necho "Filesystem Type 1K-blocks"\n' > "$dir/bin/df"
printf '#!/usr/bin/env bash\nprintf "   Device Node: /dev/disk9\\n   File System Personality:  %%s\\n" "$STUB_FS"\n' > "$dir/bin/diskutil"
printf '#!/usr/bin/env bash\necho "$1"\n' > "$dir/bin/cygpath"
printf '#!/usr/bin/env bash\necho "mounted"\n' > "$dir/bin/mountvol"
printf '#!/usr/bin/env bash\nprintf "%%s\\r\\n" "$STUB_FS"\n' > "$dir/bin/powershell"
chmod +x "$dir"/bin/*

# run <system> <kind or empty> <file system the stubs report>: sets $status; output in $dir/out, $dir/err.
run() {
  status=0
  if [ -n "$2" ]; then
    PATH="$dir/bin:$PATH" FAT_VOLUME_SYSTEM="$1" FAT_VOLUME_PATH="$dir/vol" FAT_KIND="$2" STUB_FS="$3" \
      bash "$here/check_fat_volume.sh" > "$dir/out" 2> "$dir/err" || status=$?
  else
    PATH="$dir/bin:$PATH" FAT_VOLUME_SYSTEM="$1" FAT_VOLUME_PATH="$dir/vol" STUB_FS="$3" \
      bash "$here/check_fat_volume.sh" > "$dir/out" 2> "$dir/err" || status=$?
  fi
}

run linux fat vfat
[ "$status" = 0 ] || fail "Linux fat exited $status: $(cat "$dir/err")"
grep -F "file system: vfat" "$dir/out" > /dev/null || fail "the file system is not printed: $(cat "$dir/out")"
[ ! -e "$dir/vol/whuppi-fat-volume-check" ] || fail "the check file was left on the volume"
ok "Linux: fat on vfat passes, and the check file is removed"

run linux exfat vfat
[ "$status" = 1 ] || fail "Linux exfat on vfat exited $status, expected 1"
grep -F "::error::fat-volume: expected exfat, the system reports vfat" "$dir/err" > /dev/null || fail "the error does not say what was wanted and found: $(cat "$dir/err")"
ok "Linux: exfat asked, vfat found, fails saying both"

run linux fat exfat
[ "$status" = 1 ] || fail "Linux fat on exfat exited $status, expected 1"
grep -F "expected fat, the system reports exfat" "$dir/err" > /dev/null || fail "the error does not say what was wanted and found: $(cat "$dir/err")"
ok "Linux: fat asked, exfat found, fails"

run macos fat "MS-DOS FAT32"
[ "$status" = 0 ] || fail "macOS fat exited $status: $(cat "$dir/err")"
run macos exfat "ExFAT"
[ "$status" = 0 ] || fail "macOS exfat exited $status: $(cat "$dir/err")"
run macos exfat "MS-DOS FAT32"
[ "$status" = 1 ] || fail "macOS exfat on FAT32 exited $status, expected 1"
grep -F "expected exfat, the system reports MS-DOS FAT32" "$dir/err" > /dev/null || fail "the error does not say what was wanted and found: $(cat "$dir/err")"
ok "macOS: each kind passes on its own name and fails on the other's"

run windows fat FAT32
[ "$status" = 0 ] || fail "Windows fat exited $status: $(cat "$dir/err")"
grep -F "file system: FAT32" "$dir/out" > /dev/null || fail "the carriage return of PowerShell was not removed: $(cat "$dir/out")"
run windows exfat exFAT
[ "$status" = 0 ] || fail "Windows exfat exited $status: $(cat "$dir/err")"
run windows exfat NTFS
[ "$status" = 1 ] || fail "Windows exfat on NTFS exited $status, expected 1"
grep -F "expected exfat, the system reports NTFS" "$dir/err" > /dev/null || fail "the error does not say what was wanted and found: $(cat "$dir/err")"
ok "Windows: each kind passes on its own name and fails on another file system"

run linux "" vfat
[ "$status" = 0 ] || fail "no FAT_KIND on vfat exited $status: $(cat "$dir/err")"
run linux "" exfat
[ "$status" = 1 ] || fail "no FAT_KIND on exfat exited $status, expected 1 (the default kind is fat)"
ok "no FAT_KIND means fat"

run linux ext4 vfat
[ "$status" = 1 ] || fail "an unknown kind exited $status, expected 1"
grep -F "FAT_KIND must be fat or exfat, not \"ext4\"" "$dir/err" > /dev/null || fail "the error does not name the kind: $(cat "$dir/err")"
ok "a kind that is neither fails"

chmod 555 "$dir/vol"
run linux fat vfat
chmod 755 "$dir/vol"
[ "$status" = 1 ] || fail "a folder with no write exited $status, expected 1"
grep -F "cannot write to $dir/vol" "$dir/err" > /dev/null || fail "the error does not say the write failed: $(cat "$dir/err")"
ok "a folder that takes no write fails"

status=0
PATH="$dir/bin:$PATH" FAT_VOLUME_SYSTEM=linux bash "$here/check_fat_volume.sh" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 1 ] || fail "no FAT_VOLUME_PATH exited $status, expected 1"
grep -F "FAT_VOLUME_PATH is not set" "$dir/err" > /dev/null || fail "no word of the missing variable: $(cat "$dir/err")"
ok "no FAT_VOLUME_PATH fails with what to do"

status=0
PATH="$dir/bin:$PATH" FAT_VOLUME_SYSTEM=linux FAT_VOLUME_PATH="$dir/vol" FAT_KIND=exfat STUB_FS=exfat STUB_FUSE=1 \
  bash "$here/check_fat_volume.sh" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 0 ] || fail "a FUSE exFAT mount exited $status: $(cat "$dir/err")"
status=0
PATH="$dir/bin:$PATH" FAT_VOLUME_SYSTEM=linux FAT_VOLUME_PATH="$dir/vol" FAT_KIND=exfat STUB_FS=vfat STUB_FUSE=1 \
  bash "$here/check_fat_volume.sh" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 1 ] || fail "a FUSE mount of another file system exited $status, expected 1"
ok "Linux: a FUSE mount (fuseblk) is judged by the file system on its device"

echo "check_fat_volume_test: all cases pass"
