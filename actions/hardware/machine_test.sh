#!/usr/bin/env bash
# Proves machine.sh offline: stubs of uname and sysctl on PATH and a folder in the place
# of /proc. Covers: a Mac; Linux and Windows, whose Git Bash has a /proc of its own; and
# a machine that answers nothing, whose row goes on; the maker and the x86-64 level, each
# level from its flags and one flag short of it; and a copy of the script that reads the
# level off less than its flags, which these cases refuse. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/proc" "$dir/none"
fail() { echo "FAIL: $1" >&2; exit 1; }

cat > "$dir/bin/uname" <<'STUB'
#!/usr/bin/env bash
echo "$SYSTEM"
STUB
cat > "$dir/bin/sysctl" <<'STUB'
#!/usr/bin/env bash
[ -z "${SILENT:-}" ] || exit 1
case "$2" in
  machdep.cpu.brand_string) echo "${BRAND:-Apple M1 (Virtual)}" ;;
  machdep.cpu.vendor) [ -n "${VENDOR:-}" ] || exit 1; echo "$VENDOR" ;;
  hw.ncpu) echo 3 ;;
  hw.memsize) echo 7516192768 ;;
  vm.loadavg) echo "{ 163.17 116.61 55.85 }" ;;
esac
STUB
chmod +x "$dir/bin/uname" "$dir/bin/sysctl"
printf 'processor\t: 0\nmodel name\t: AMD EPYC 7763 64-Core Processor\n\nprocessor\t: 1\nmodel name\t: AMD EPYC 7763 64-Core Processor\n' > "$dir/proc/cpuinfo"
printf 'MemTotal:       16373968 kB\nMemFree:         1000000 kB\n' > "$dir/proc/meminfo"
printf '0.52 0.31 0.12 2/345 6789\n' > "$dir/proc/loadavg"

# says <name> <expected line> [VAR=value...]
says() {
  local name="$1" want="$2" out
  shift 2
  out="$(env PATH="$dir/bin:$PATH" MACHINE_PROC="$dir/proc" "$@" bash "$here/machine.sh" 2>&1)" || fail "$name: it failed: $out"
  [ "$out" = "$want" ] || fail "$name: got '$out', expected '$want'"
  echo "ok: $name"
}
amd="row: this machine has 2 processors (AMD EPYC 7763 64-Core Processor), 15.6 GB of memory and a load of 0.52 0.31 0.12"
says "a Mac" "row: this machine has 3 processors (Apple M1 (Virtual)), 7.0 GB of memory and a load of 163.17 116.61 55.85" SYSTEM=Darwin
says "Linux" "$amd" SYSTEM=Linux
says "Windows" "$amd" SYSTEM=MINGW64_NT-10.0-26100
unknown="row: this machine has ? processors (?), ? GB of memory and a load of ?"
says "a Mac that answers nothing fails no row" "$unknown" SYSTEM=Darwin SILENT=1
says "a system with no /proc fails no row" "$unknown" SYSTEM=Linux MACHINE_PROC="$dir/none"
says "an Intel Mac says its maker, and no level" "row: this machine has 3 processors (Intel(R) Core(TM) i7-8700B; maker intel), 7.0 GB of memory and a load of 163.17 116.61 55.85" \
  SYSTEM=Darwin VENDOR=GenuineIntel "BRAND=Intel(R) Core(TM) i7-8700B"

v1="fpu cx8 cmov mmx fxsr sse2 syscall lm"
v2="$v1 cx16 lahf_lm popcnt pni sse4_1 sse4_2 ssse3"
v3="$v2 avx avx2 bmi1 bmi2 f16c fma abm movbe xsave"
v4="$v3 avx512f avx512bw avx512cd avx512dq avx512vl"
# cpu <folder> <vendor> <flags> [name]
cpu() {
  mkdir -p "$dir/$1"
  printf 'processor\t: 0\nvendor_id\t: %s\nmodel name\t: %s\nflags\t\t: %s\n' "$2" "${4:-CPU}" "$3" > "$dir/$1/cpuinfo"
  cp "$dir/proc/meminfo" "$dir/proc/loadavg" "$dir/$1/"
}
# kind <name> <folder> <what stands after the processor's name>
kind() {
  says "$1" "row: this machine has 1 processors (CPU$3), 15.6 GB of memory and a load of 0.52 0.31 0.12" SYSTEM=Linux MACHINE_PROC="$dir/$2"
}
cpu v1 GenuineIntel "$v1"
cpu v2 GenuineIntel "$v2"
cpu v3 AuthenticAMD "$v3"
cpu v4 AuthenticAMD "$v4"
cpu short GenuineIntel "${v4% avx512vl}"  # AVX-512 in part, as a hypervisor can leave it
cpu bare AuthenticAMD ""
cpu other HygonGenuine "$v3"
cpu unnamed "" "$v2"
kind "the baseline" v1 "; maker intel, x86-64"
kind "level 2" v2 "; maker intel, x86-64-v2"
kind "level 3" v3 "; maker amd, x86-64-v3"
kind "level 4" v4 "; maker amd, x86-64-v4"
kind "one flag short of level 4 is level 3" short "; maker intel, x86-64-v3"
kind "no flags, no level" bare "; maker amd"
kind "a maker with no word of ours is said as the kernel says it" other "; maker HygonGenuine, x86-64-v3"
kind "no vendor, the level alone" unnamed "; x86-64-v2"

# A copy that takes avx512f for level 4 gives the short machine a level it does not have.
sed 's/has "${v4\[@\]}"/has avx512f/' "$here/machine.sh" > "$dir/broken.sh"
if env PATH="$dir/bin:$PATH" SYSTEM=Linux MACHINE_PROC="$dir/short" PLACES_FILE="$here/../../tool/support_matrix/data/places.json" bash "$dir/broken.sh" | grep -F 'x86-64-v3' > /dev/null; then
  fail "the case of one flag short does not see a script that asks for less"
fi
echo "ok: a script that asks for one flag of level 4 is caught"

# The action prints it first, and row-setup calls the action once the row is read, before
# any capability.
[ "$(yq -r '.runs.steps[1].run' "$here/action.yml")" = 'bash "$GITHUB_ACTION_PATH/machine.sh"' ] || fail "the action does not say this line first after the check of the machine"
steps="$(yq -r '.runs.steps[:3] | .[] | .run // .uses' "$here/../row-setup/action.yml" | tr '\n' ' ')"
case "$steps" in *start_clock.sh*resolve_row.sh*actions/hardware@*) ;; *) fail "row-setup does not start with the clock, the row and this action: $steps" ;; esac
echo "ok: row-setup prints it at its start"

echo "machine_test: all cases pass"
