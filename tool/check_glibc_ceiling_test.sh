#!/usr/bin/env bash
# Proves tool/check_glibc_ceiling.sh offline. A fixture library is the first 20
# bytes of an ELF header, written here; what a reader says about it is a file
# beside it, in the form readelf or objdump prints it for a real library (the
# forms recorded from libgcc_s of ubuntu:22.04). The reader is a stub on
# READELF or OBJDUMP, so the test needs no binutils. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
check="$here/check_glibc_ceiling.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The stubs print <library>.needs and <library>.syms, the reader's two answers.
cat >"$work/readelf" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -V) cat "$3.needs" ;;
  --dyn-syms) cat "$3.syms" ;;
  -d) [ ! -f "$3.dyn" ] || cat "$3.dyn" ;;
esac
EOF
cat >"$work/objdump" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -p) cat "$2.needs" ;;
  -T) cat "$2.syms" ;;
esac
EOF
chmod +x "$work/readelf" "$work/objdump"

# elf <file> <e_machine byte, hex>: a little-endian ELF64 header's first 20 bytes.
elf() { printf '\177ELF\002\001\001\0\0\0\0\0\0\0\0\0\003\0'"\\$(printf '%o' "0x$2")"'\0' >"$1"; }
x86=3e
arm=b7

# needs <library> <version>...: readelf -V -W of a library asking for them, with
# a definition section of its own, which is not an ask.
needs() {
  local lib="$1" v
  shift
  {
    printf "Version symbols section '.gnu.version' contains 4 entries:\n"
    printf ' Addr: 0000000000000f00  Offset: 0x000f00  Link: 5 (.dynsym)\n'
    printf "Version definition section '.gnu.version_d' contains 1 entries:\n"
    printf '  0x0000: Rev: 1  Flags: BASE  Index: 1  Cnt: 1  Name: GLIBC_9.9\n'
    printf "Version needs section '.gnu.version_r' contains 1 entries:\n"
    printf ' Addr: 0000000000002730  Offset: 0x002730  Link: 5 (.dynstr)\n'
    printf '  0x0000: Version: 1  File: libc.so.6  Cnt: %d\n' "$#"
    for v in "$@"; do printf '  0x0010:   Name: %s  Flags: none  Version: 2\n' "$v"; done
  } >"$lib.needs"
}

# syms <library> <symbol@VERSION>...: readelf --dyn-syms -W.
syms() {
  local lib="$1" s i=0
  shift
  {
    printf "Symbol table '.dynsym' contains %d entries:\n" "$#"
    for s in "$@"; do
      i=$((i + 1))
      printf '     %d: 0000000000000000     0 FUNC    GLOBAL DEFAULT   UND %s (2)\n' "$i" "$s"
    done
  } >"$lib.syms"
}

# run <name> <want exit> <text> <floor> <library>...
run() {
  local name="$1" want="$2" text="$3" floor="$4" status=0 out
  shift 4
  out=$(READELF="$work/readelf" bash "$check" --glibc "$floor" "$@" 2>&1) || status=$?
  [ "$status" = "$want" ] || fail "$name: exit $status, want $want: $out"
  case "$out" in
    *"$text"*) ok "$name" ;;
    *) fail "$name: no '$text' in: $out" ;;
  esac
}

lib="$work/lib.so"
elf "$lib" $x86
base=(GLIBC_2.2.5 GLIBC_2.14 GLIBC_2.28 GCC_7.0.0 GLIBCXX_3.4.25 CXXABI_1.3.11 CXXABI_TM_1 CXXABI_FLOAT128)
needs "$lib" "${base[@]}"
syms "$lib" free@GLIBC_2.2.5
run "a library at the floor passes, and its own definitions are no ask" 0 \
  "needs glibc 2.28, libgcc 7.0.0, libstdc++ 3.4.25, C++ ABI 1.3.11; the floor is glibc 2.28" 2.28 "$lib"

needs "$lib" "${base[@]}" GLIBC_2.29
syms "$lib" statx@GLIBC_2.29 free@GLIBC_2.2.5
run "a newer glibc fails and names the version and its symbol" 1 \
  "lib.so asks for GLIBC_2.29 (statx), above the glibc 2.28 floor" 2.28 "$lib"

needs "$lib" GLIBC_2.28 GCC_11.0
syms "$lib" __divti3@GCC_11.0
run "a newer libgcc fails" 1 "GCC_11.0 (__divti3), above the GCC_7.0.0 that a glibc 2.28 system has" 2.28 "$lib"

needs "$lib" GLIBC_2.28 GLIBCXX_3.4.29
syms "$lib" _ZSt1@GLIBCXX_3.4.29
run "a newer libstdc++ fails" 1 "above the GLIBCXX_3.4.25 that" 2.28 "$lib"

needs "$lib" GLIBC_2.28 CXXABI_1.3.13
syms "$lib" __cxa_x@CXXABI_1.3.13
run "a newer C++ ABI fails" 1 "above the CXXABI_1.3.11 that" 2.28 "$lib"

needs "$lib" GLIBC_2.28 GLIBC_ABI_DT_RELR
syms "$lib" free@GLIBC_2.28
run "a loader feature the floor lacks fails" 1 "GLIBC_ABI_DT_RELR, a name no system at glibc 2.28 has" 2.28 "$lib"

needs "$lib" GLIBC_2.28 GLIBC_PRIVATE
run "a private interface fails" 1 "asks for GLIBC_PRIVATE" 2.28 "$lib"

needs "$lib" GLIBC_2.17 CXXABI_FLOAT128
run "a named version the floor's systems lack fails" 1 "CXXABI_FLOAT128, a name no system at glibc 2.17 has" 2.17 "$lib"

elf "$lib" $arm
needs "$lib" GLIBC_2.34 GCC_11.0
syms "$lib" __divti3@GCC_11.0
run "the line of the library's own machine is taken: GCC_11.0 is at glibc 2.34 on aarch64" 0 \
  "(aarch64): needs glibc 2.34, libgcc 11.0" 2.34 "$lib"
elf "$lib" $x86
run "and is above it on x86_64" 1 "above the GCC_7.0.0 that a glibc 2.34 system has" 2.34 "$lib"

# A version flagged WEAK may be missing, so it asks nothing; a weak symbol with a
# version that is not flagged weak still stops an older loader.
needs "$lib" GLIBC_2.28 GLIBC_2.34
sed 's/Name: GLIBC_2.34  Flags: none/Name: GLIBC_2.34  Flags: WEAK/' "$lib.needs" >"$lib.needs.tmp" && mv "$lib.needs.tmp" "$lib.needs"
syms "$lib" close_range@GLIBC_2.34
run "a version flagged weak asks nothing" 0 "needs glibc 2.28;" 2.28 "$lib"
needs "$lib" GLIBC_2.28 GLIBC_2.34
run "a version not flagged weak asks, whatever its symbol's binding" 1 "asks for GLIBC_2.34" 2.28 "$lib"

# A library that packs its relocations needs glibc 2.36 though it asks for no name.
needs "$lib" GLIBC_2.28
syms "$lib" free@GLIBC_2.28
printf ' 0x0000000000000024 (RELR)               0x428\n' >"$lib.dyn"
run "packed relocations fail a floor below 2.36" 1 "DT_RELR), which needs glibc 2.36, above the glibc 2.28 floor" 2.28 "$lib"
printf ' 0x000000000000000f (RPATH)              Library rpath: [x]\n' >"$lib.dyn"
run "a library that packs nothing passes" 0 "needs glibc 2.28" 2.28 "$lib"
rm "$lib.dyn"

# A version that is no number stops the check, and is not read as above the floor.
needs "$lib" GLIBC_2.28 GLIBC_2.x
run "a version that is no number cannot be judged" 2 "is not a version number" 2.28 "$lib"

# Several libraries: every one is checked, and one above fails the run.
good="$work/good.so"
bad="$work/bad.so"
elf "$good" $x86
elf "$bad" $x86
needs "$good" GLIBC_2.28
needs "$bad" GLIBC_2.31
syms "$good" free@GLIBC_2.28
syms "$bad" x@GLIBC_2.31
run "one library above fails a run of two" 1 "good.so (x86_64): needs glibc 2.28" 2.28 "$good" "$bad"
run "the other library of the run is named" 1 "bad.so asks for GLIBC_2.31" 2.28 "$good" "$bad"

run "a floor with no line is refused" 2 "no line for glibc 2.30 on x86_64" 2.30 "$good"
printf '#!/bin/sh\necho text\n' >"$work/script.so"
run "a file that is not ELF fails" 2 "is not an ELF file" 2.28 "$work/script.so"
elf "$work/mips.so" 08
run "a machine with no line is refused" 2 "machine the table has no line for" 2.28 "$work/mips.so"
run "a missing file is refused" 2 "is missing" 2.28 "$work/none.so"
needs "$lib" GCC_3.0
run "a library that asks for no glibc version is refused" 2 "asks for no glibc version" 2.28 "$lib"

status=0
out=$(READELF="$work/nothing" bash "$check" --glibc 2.28 "$good" 2>&1) || status=$?
[ "$status" = 2 ] || fail "a missing reader: exit $status: $out"
ok "a reader that is not there is refused"

# The objdump form, on a path with no readelf.
mkdir -p "$work/path"
for p in bash od tr awk sort cat basename dirname; do
  found=$(command -v "$p") || fail "$p is not installed"
  ln -s "$found" "$work/path/$p"
done
odump="$work/od.so"
elf "$odump" $x86
{
  printf '\nVersion definitions:\n1 0x01 0x01 libx.so\n\nVersion References:\n  required from libc.so.6:\n'
  printf '    0x069691b5 0x00 18 GLIBC_2.35\n    0x09691a75 0x00 15 GLIBC_2.2.5\n'
} >"$odump.needs"
{
  printf '0000000000000000      DF *UND*\t0000000000000000 (GLIBC_2.35) _dl_find_object\n'
  printf '0000000000000000      DF *UND*\t0000000000000000 (GLIBC_2.2.5) free\n'
} >"$odump.syms"
status=0
out=$(PATH="$work/path" OBJDUMP="$work/objdump" bash "$check" --glibc 2.28 "$odump" 2>&1) || status=$?
[ "$status" = 1 ] || fail "objdump: exit $status, want 1: $out"
case "$out" in
  *"asks for GLIBC_2.35 (_dl_find_object), above the glibc 2.28 floor"*) ok "objdump's two forms are read, and the definitions are no ask" ;;
  *) fail "objdump: $out" ;;
esac
status=0
out=$(PATH="$work/path" OBJDUMP="$work/nothing" bash "$check" --glibc 2.28 "$odump" 2>&1) || status=$?
[ "$status" = 2 ] || fail "no reader at all: exit $status: $out"
case "$out" in
  *"no readelf, llvm-readelf or objdump"*) ok "no readelf, llvm-readelf or objdump: refused, naming them" ;;
  *) fail "no reader at all: $out" ;;
esac

# The table: every line has its columns, and no floor has two lines for a machine.
awk -F'\t' '$0 !~ /^#/ && (NF != 7 || $1 !~ /^[0-9]+[.][0-9]+$/) { print "bad line: " $0; bad = 1 }
  $0 !~ /^#/ { if (seen[$1 FS $2]++) { print "twice: " $1 " " $2; bad = 1 } }
  END { exit bad }' "$here/glibc_floors.tsv" || fail "tool/glibc_floors.tsv is malformed"
ok "the table's lines are whole and unique"

echo "check_glibc_ceiling_test: all cases pass"
