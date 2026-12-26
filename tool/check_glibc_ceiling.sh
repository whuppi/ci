#!/usr/bin/env bash
# shellcheck shell=bash
# A package runs it through tool/ci_tool.sh at the release its workflows pin
# (docs/ARCHITECTURE.md). Edit it here, in whuppi/ci: a package holds no copy of it.
#
# The symbol ceiling of a Linux library, in the manner of Python's auditwheel:
# every version a library asks the system for must exist on a system at the
# floor. It reads the library, runs nothing in it, and fails when the library
# asks for a newer GLIBC_, GCC_, GLIBCXX_ or CXXABI_ version than the floor
# allows, or for a name with no number (a loader feature such as
# GLIBC_ABI_DT_RELR, or GLIBC_PRIVATE) that the floor's systems do not have.
#
# What the loader reads decides. A version whose entry is flagged WEAK may be
# missing, so it asks nothing. A weak symbol is not enough: with a version that is
# not flagged weak, an older loader refuses the library (GNU ld and lld leave the
# flag off). A library that packs its relocations (DT_RELR) needs glibc 2.36
# even when it asks for no GLIBC_ABI_DT_RELR.
#
#   bash tool/check_glibc_ceiling.sh --glibc <x.y> <library>...
#
# The floor is the caller's number: a package keeps it in its own pins. What the
# oldest libgcc_s and libstdc++ of that glibc hold is tool/glibc_floors.tsv, by
# architecture (x86_64, aarch64), read from each library's ELF header. A floor or
# an architecture with no line there is refused, never guessed.
#
# Reads with readelf, else llvm-readelf, else objdump. READELF names another
# readelf, OBJDUMP another objdump.
#
# Exit 0: every library is at or below the floor. 1: a library is above it.
# 2: the check could not run (no tool, no table line, a file that is missing,
# not ELF, or asks for no glibc version).
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
table="$here/glibc_floors.tsv"

cannot() { echo "::error::check_glibc_ceiling: cannot run: $1" >&2; exit 2; }
usage() { echo "usage: bash tool/check_glibc_ceiling.sh --glibc <x.y> <library>..." >&2; exit 2; }

[ $# -ge 3 ] && [ "$1" = --glibc ] || usage
floor="$2"
shift 2
[[ "$floor" =~ ^[0-9]+\.[0-9]+$ ]] || cannot "'$floor' is not a glibc version (x.y)"
[ -f "$table" ] || cannot "the table $table is missing"

# The reader of the library's versions.
if [ -n "${READELF:-}" ]; then
  command -v "$READELF" >/dev/null 2>&1 || cannot "READELF=$READELF is not a program"
  reader=readelf readelf_bin="$READELF"
elif command -v readelf >/dev/null 2>&1; then
  reader=readelf readelf_bin=readelf
elif command -v llvm-readelf >/dev/null 2>&1; then
  reader=readelf readelf_bin=llvm-readelf
elif command -v "${OBJDUMP:-objdump}" >/dev/null 2>&1; then
  reader=objdump objdump_bin="${OBJDUMP:-objdump}"
else
  cannot "no readelf, llvm-readelf or objdump (brew install binutils / apt-get install binutils)"
fi

# The versions the library asks for, one a line. Only the versions it needs:
# a library's own version definitions are not asks.
needed_versions() {
  if [ "$reader" = readelf ]; then
    "$readelf_bin" -V -W "$1" | awk '
      /^Version needs section/ { on = 1; next }
      /^Version (symbols|definition) section/ { on = 0 }
      on && !/Flags: WEAK/ && match($0, /Name: [^ ]+/) { print substr($0, RSTART + 6, RLENGTH - 6) }'
  else
    "$objdump_bin" -p "$1" | awk '
      /^Version References:/ { on = 1; next }
      on && /^[^ \t]/ { on = 0 }
      on && /^[ \t]+0x/ && $2 != "0x02" { print $NF }'
  fi
}

# The dynamic symbols, one line a symbol: <version> <symbol>.
versioned_symbols() {
  if [ "$reader" = readelf ]; then
    "$readelf_bin" --dyn-syms -W "$1" | awk '
      $7 == "UND" && index($8, "@") { n = $8; sub(/@.*/, "", n); v = $8; sub(/^[^@]*@+/, "", v); print v, n }'
  else
    "$objdump_bin" -T "$1" | awk '
      /\*UND\*/ && NF >= 2 { v = $(NF - 1); gsub(/[()]/, "", v); print v, $NF }'
  fi
}

# Whether the library's dynamic section packs relative relocations.
packs_relocations() {
  local dynamic
  if [ "$reader" = readelf ]; then
    dynamic=$("$readelf_bin" -d -W "$1") || cannot "$reader could not read $1"
    [[ "$dynamic" == *"(RELR)"* ]]
  else
    dynamic=$("$objdump_bin" -p "$1") || cannot "$reader could not read $1"
    grep -qE '^ +RELR +0x' <<<"$dynamic"
  fi
}

# True when version $1 (X.Y[.Z]) is above $2, part by part.
above() {
  local -a a b
  local i
  [[ "$1" =~ ^[0-9]+(\.[0-9]+)*$ && "$2" =~ ^[0-9]+(\.[0-9]+)*$ ]] || cannot "'$1' or '$2' is not a version number"
  IFS=. read -r -a a <<<"$1"
  IFS=. read -r -a b <<<"$2"
  for i in 0 1 2 3; do
    if [ "$((10#${a[i]:-0}))" -ne "$((10#${b[i]:-0}))" ]; then
      [ "$((10#${a[i]:-0}))" -gt "$((10#${b[i]:-0}))" ]
      return  # passes: the status of the comparison of the first part that differs
    fi
  done
  return 1
}

# The machine an ELF library is built for, from its header.
machine_of() {
  local head
  head=$(od -An -tx1 -N20 "$1" | tr -d ' \n')
  [ "${head:0:8}" = 7f454c46 ] || cannot "$1 is not an ELF file"
  [ "${head:10:2}" = 01 ] || cannot "$1 is a big-endian ELF file, which the table has no line for"
  case "${head:36:4}" in
    3e00) echo x86_64 ;;
    b700) echo aarch64 ;;
    *) cannot "$1 is built for a machine the table has no line for (ELF e_machine ${head:36:4})" ;;
  esac
}

# Sets gcc_max, glibcxx_max, cxxabi_max and named from the table's line.
table_line() {
  local arch="$1" line
  line=$(awk -F'\t' -v g="$floor" -v a="$arch" '$0 !~ /^#/ && $1 == g && $2 == a' "$table")
  [ -n "$line" ] || cannot "tool/glibc_floors.tsv has no line for glibc $floor on $arch; read the limits from two systems at that glibc and add it, never guess them"
  IFS=$'\t' read -r _ _ gcc_max glibcxx_max cxxabi_max named _ <<<"$line"
}

bad=0
report() { # library version limit-text
  local symbols
  symbols=$(versioned_symbols "$1" | awk -v v="$2" '$1 == v { print $2 }' | sort -u | awk 'NR <= 5 { printf "%s%s", (NR > 1 ? ", " : ""), $0 } NR == 6 { printf ", and more" }')
  echo "::error::$(basename "$1") asks for $2${symbols:+ ($symbols)}, $3" >&2
  bad=1
}

# The highest numbered version of a family in $versions, or nothing.
highest() {
  local v top=""
  while IFS= read -r v; do
    case "$v" in "$1"_[0-9]*) v="${v#"$1"_}" ;; *) continue ;; esac
    if [ -z "$top" ] || above "$v" "$top"; then top="$v"; fi
  done <<<"$versions"
  printf '%s' "$top"
}

for lib in "$@"; do
  [ -f "$lib" ] || cannot "$lib is missing or is not a file"
  arch=$(machine_of "$lib")
  table_line "$arch"
  versions=$(needed_versions "$lib") || cannot "$reader could not read $lib"
  versions=$(sort -u <<<"$versions")
  [ -n "$(highest GLIBC)" ] || cannot "$lib asks for no glibc version: it is not a library linked against glibc"
  summary="needs glibc $(highest GLIBC)"
  [ -z "$(highest GCC)" ] || summary="$summary, libgcc $(highest GCC)"
  [ -z "$(highest GLIBCXX)" ] || summary="$summary, libstdc++ $(highest GLIBCXX)"
  [ -z "$(highest CXXABI)" ] || summary="$summary, C++ ABI $(highest CXXABI)"
  echo "$(basename "$lib") ($arch): $summary; the floor is glibc $floor"
  while IFS= read -r v; do
    case "$v" in
      GLIBC_[0-9]*) limit="$floor" family=GLIBC ;;
      GCC_[0-9]*) limit="$gcc_max" family=GCC ;;
      GLIBCXX_[0-9]*) limit="$glibcxx_max" family=GLIBCXX ;;
      CXXABI_[0-9]*) limit="$cxxabi_max" family=CXXABI ;;
      GLIBC_* | GCC_* | GLIBCXX_* | CXXABI_*)
        case ",$named," in
          *,"$v",*) ;;
          *) report "$lib" "$v" "a name no system at glibc $floor has" ;;
        esac
        continue
        ;;
      *) continue ;;
    esac
    if above "${v#"$family"_}" "$limit"; then
      if [ "$family" = GLIBC ]; then
        report "$lib" "$v" "above the glibc $floor floor"
      else
        report "$lib" "$v" "above the ${family}_$limit that a glibc $floor system has"
      fi
    fi
  done <<<"$versions"
  if packs_relocations "$lib" && ! grep -qx 'GLIBC_ABI_DT_RELR' <<<"$versions" && above 2.36 "$floor"; then
    echo "::error::$(basename "$lib") packs its relative relocations (DT_RELR), which needs glibc 2.36, above the glibc $floor floor" >&2
    bad=1
  fi
done
exit "$bad"
