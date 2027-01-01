#!/usr/bin/env bash
# Proves check_row.sh offline, with stubs for the programs the report asks.
#
# The check decides one thing: what a row's make target ran on is what the row
# asked for. Covers: a Linux host with a JDK, a display, a writable kvm device
# and a Dart SDK passes and writes the report; each of the four missing fails
# and names itself; macOS needs a JDK and a Dart SDK only; a Dart SDK that does
# not run fails; a row in a machine (WHERE=ubuntu-20.04) needs a Dart SDK and
# the machine's own check, which is handed the image's name and whose failure
# fails the row, and needs no JDK; WHERE on a system that is not Linux fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# A program that prints what it is given and exits with the given code.
stub() {  # <file> <exit code> <text it prints>
  printf '#!/usr/bin/env bash\necho "%s"\nexit %s\n' "$3" "$2" > "$1"
  chmod +x "$1"
}
# A uname that answers -s with the system and -r with the kernel.
stub_uname() {  # <file> <system>
  printf '#!/usr/bin/env bash\ncase "$1" in -s) echo "%s" ;; *) echo "5.15.0-test" ;; esac\n' "$2" > "$1"
  chmod +x "$1"
}

stub "$dir/ldd" 0 "ldd (test libc) 2.39"
stub "$dir/java" 0 "openjdk version 17"
stub "$dir/fvm" 0 "Dart SDK version: 3.50.1 (stable)"
printf '#!/usr/bin/env bash\necho "$WHERE" > "%s/vm_check_where"\necho "machine ok"\n' "$dir" > "$dir/vm_check"
chmod +x "$dir/vm_check"
: > "$dir/kvm"

# run <system> <where> [VAR=value]...: sets $status; output in $dir/out, $dir/err,
# the report in $dir/report/report.txt. Defaults are a machine that has it all;
# a VAR=value after the two words replaces one program or file.
run() {
  local system="$1" where="$2"
  shift 2
  stub_uname "$dir/uname" "$system"
  rm -rf "$dir/report" "$dir/vm_check_where"
  status=0
  env DISPLAY=:99 WHERE="$where" \
    MAKE_TARGET_REPORT="$dir/report/report.txt" MAKE_TARGET_UNAME="$dir/uname" MAKE_TARGET_LDD="$dir/ldd" \
    MAKE_TARGET_KVM="$dir/kvm" MAKE_TARGET_JAVA="$dir/java" MAKE_TARGET_FVM="$dir/fvm" MAKE_TARGET_VM_CHECK="$dir/vm_check" \
    "$@" bash "$here/check_row.sh" > "$dir/out" 2> "$dir/err" || status=$?
}
err_has() { grep -F "$1" "$dir/err" > /dev/null || fail "the error lacks '$1': $(cat "$dir/err")"; }

run Linux host
[ "$status" = 0 ] || fail "a complete Linux host exited $status: $(cat "$dir/err")"
for want in '5.15.0-test' 'ldd (test libc) 2.39' 'java=present' 'display=set' 'kvm=writable' 'Dart SDK version: 3.50.1' 'WHERE=host'; do
  grep -F "$want" "$dir/report/report.txt" > /dev/null || fail "the report lacks $want: $(cat "$dir/report/report.txt")"
done
ok "a Linux host with a JDK, a display, kvm and a Dart SDK passes, and the report holds them"

run Linux host MAKE_TARGET_JAVA="$dir/no-java"
[ "$status" = 1 ] || fail "no JDK exited $status, expected 1"
err_has "wanted a JDK (java=present) on the host, found none"
ok "a Linux host without a JDK fails"

run Linux host DISPLAY=
[ "$status" = 1 ] || fail "no display exited $status, expected 1"
err_has "wanted a display (display=set) on Linux, found none"
ok "a Linux host without a display fails"

run Linux host MAKE_TARGET_KVM="$dir/no-kvm"
[ "$status" = 0 ] || fail "no kvm exited $status, expected 0: $(cat "$dir/err")"
ok "the kvm device is recorded and not asked for"

stub "$dir/fvm-broken" 3 "fvm: no SDK"
run Linux host MAKE_TARGET_FVM="$dir/fvm-broken"
[ "$status" = 1 ] || fail "a Dart SDK that fails exited $status, expected 1"
err_has "'fvm dart --version' failed with exit 3: fvm: no SDK"
ok "a Dart SDK that does not run fails and says why"

stub "$dir/fvm-silent" 0 "something else"
run Linux host MAKE_TARGET_FVM="$dir/fvm-silent"
[ "$status" = 1 ] || fail "a Dart SDK that says no version exited $status, expected 1"
err_has "wanted the Dart SDK version in"
ok "a Dart SDK that prints no version fails"

run Darwin host DISPLAY= MAKE_TARGET_KVM="$dir/no-kvm" MAKE_TARGET_LDD="$dir/no-ldd"
[ "$status" = 0 ] || fail "macOS with a JDK exited $status: $(cat "$dir/err")"
ok "macOS needs a JDK and a Dart SDK, and no display or kvm"

run Darwin host DISPLAY= MAKE_TARGET_JAVA="$dir/no-java"
[ "$status" = 1 ] || fail "macOS without a JDK exited $status, expected 1"
err_has "wanted a JDK (java=present) on the host"
ok "macOS without a JDK fails"

run Linux ubuntu-20.04 MAKE_TARGET_JAVA="$dir/no-java" MAKE_TARGET_KVM="$dir/no-kvm"
[ "$status" = 0 ] || fail "a machine row exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/vm_check_where")" = ubuntu-20.04 ] || fail "the machine's check was not given the image: $(cat "$dir/vm_check_where" 2>/dev/null)"
ok "a row in a machine needs no JDK or kvm, and the machine's check is given the image"

run Linux ubuntu-20.04 DISPLAY= MAKE_TARGET_JAVA="$dir/no-java"
[ "$status" = 1 ] || fail "a machine row without a display exited $status, expected 1"
err_has "wanted a display (display=set) on Linux, found none"
ok "a row in a machine without a display fails"

stub "$dir/vm_check" 1 "machine wrong"
run Linux ubuntu-20.04 MAKE_TARGET_JAVA="$dir/no-java"
[ "$status" = 1 ] || fail "a failing machine check exited $status, expected 1"
ok "a machine whose own check fails fails the row"

run Darwin ubuntu-20.04
[ "$status" = 1 ] || fail "a machine row on macOS exited $status, expected 1"
err_has "wanted a Linux machine for WHERE=ubuntu-20.04, found Darwin"
ok "WHERE on a system that is not Linux fails"

# A virtual Mac of the table of places: macOS at the table's version, no JDK and no display.
printf '{"machines":{"mac-26":{"version":"26.6.2"}}}\n' > "$dir/places.json"
stub "$dir/sw_vers" 0 "26.6.2"
run Darwin mac-26 DISPLAY= MAKE_TARGET_JAVA="$dir/no-java" MAKE_TARGET_PLACES="$dir/places.json" MAKE_TARGET_SW_VERS="$dir/sw_vers"
[ "$status" = 0 ] || fail "a row in a virtual Mac exited $status: $(cat "$dir/err")"
[ ! -e "$dir/vm_check_where" ] || fail "the Linux machine's check ran for a virtual Mac"
ok "a row in a virtual Mac passes on macOS at the table's version, with no JDK and no display"
stub "$dir/sw_vers" 0 "27.2"
run Darwin mac-26 DISPLAY= MAKE_TARGET_PLACES="$dir/places.json" MAKE_TARGET_SW_VERS="$dir/sw_vers"
[ "$status" = 1 ] || fail "another macOS exited $status, expected 1"
err_has "wanted macOS 26.6.2 for WHERE=mac-26, which the table of places names, found 27.2"
run Linux mac-26 MAKE_TARGET_PLACES="$dir/places.json"
[ "$status" = 1 ] || fail "a virtual Mac on Linux exited $status, expected 1"
err_has "wanted macOS for WHERE=mac-26, found Linux"
ok "another version and another system are red"

echo "check_row_test: all cases pass"
