#!/usr/bin/env bash
# Proves check_linux_vm.sh offline, with a file and two stubs for what the machine says.
#
# The check decides one thing: the machine is the image the capability boots.
# Covers: Ubuntu 20.04 with its kernel and C library passes and prints all
# three; another release fails and names the one wanted and the one found;
# another kernel fails; another C library fails; WHERE=host fails; an image
# that is not known fails; no WHERE means the capability's default image.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

stub() {  # <file> <text it prints>
  printf '#!/usr/bin/env bash\necho "%s"\n' "$2" > "$1"
  chmod +x "$1"
}

# run <image or -> <release> <kernel> <libc line>: sets $status; output in $dir/out, $dir/err.
run() {
  printf 'NAME="Ubuntu"\nVERSION_ID="%s"\n' "$2" > "$dir/os-release"
  stub "$dir/uname" "$3"
  stub "$dir/ldd" "$4"
  status=0
  if [ "$1" = - ]; then unset WHERE; else export WHERE="$1"; fi
  LINUX_VM_OS_RELEASE="$dir/os-release" LINUX_VM_UNAME="$dir/uname" LINUX_VM_LDD="$dir/ldd" \
    bash "$here/check_linux_vm.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

libc20="ldd (Ubuntu GLIBC 2.31-0ubuntu9.16) 2.31"

run ubuntu-20.04 20.04 5.4.0-216-generic "$libc20"
[ "$status" = 0 ] || fail "Ubuntu 20.04 exited $status: $(cat "$dir/err")"
for want in 'VERSION_ID="20.04"' '5.4.0-216-generic' 'GLIBC 2.31'; do
  grep -F "$want" "$dir/out" > /dev/null || fail "the output lacks $want: $(cat "$dir/out")"
done
ok "Ubuntu 20.04 with its kernel and C library passes, and all three are printed"

run ubuntu-20.04 24.04 5.4.0-216-generic "$libc20"
[ "$status" = 1 ] || fail "another release exited $status, expected 1"
grep -F 'wanted VERSION_ID "20.04" for ubuntu-20.04, found: VERSION_ID="24.04"' "$dir/err" > /dev/null || fail "the error does not name both releases: $(cat "$dir/err")"
ok "another release fails, naming the one wanted and the one found"

run ubuntu-20.04 20.04 6.8.0-60-generic "$libc20"
[ "$status" = 1 ] || fail "another kernel exited $status, expected 1"
grep -F "wanted a kernel 5.4.* for ubuntu-20.04, found 6.8.0-60-generic" "$dir/err" > /dev/null || fail "the error does not name the kernel: $(cat "$dir/err")"
ok "another kernel fails"

run ubuntu-20.04 20.04 5.4.0-216-generic "ldd (Ubuntu GLIBC 2.39-0ubuntu8) 2.39"
[ "$status" = 1 ] || fail "another C library exited $status, expected 1"
grep -F "wanted the C library 2.31 for ubuntu-20.04, found ldd (Ubuntu GLIBC 2.39-0ubuntu8) 2.39" "$dir/err" > /dev/null || fail "the error does not name the library: $(cat "$dir/err")"
ok "another C library fails"

run host 20.04 5.4.0-216-generic "$libc20"
[ "$status" = 1 ] || fail "WHERE=host exited $status, expected 1"
grep -F "found the runner itself: WHERE says host" "$dir/err" > /dev/null || fail "the error does not say the machine is the runner: $(cat "$dir/err")"
ok "WHERE=host fails"

run ubuntu-18.04 20.04 5.4.0-216-generic "$libc20"
[ "$status" = 1 ] || fail "an unknown image exited $status, expected 1"
grep -F "the image ubuntu-18.04 is not known" "$dir/err" > /dev/null || fail "the error does not name the image: $(cat "$dir/err")"
ok "an image that is not known fails"

run - 20.04 5.4.0-216-generic "$libc20"
[ "$status" = 0 ] || fail "no WHERE exited $status: $(cat "$dir/err")"
ok "no WHERE means the capability's default image"

echo "check_linux_vm_test: all cases pass"
