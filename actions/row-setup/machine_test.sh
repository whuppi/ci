#!/usr/bin/env bash
# Proves machine.sh offline: stubs of uname and sysctl on PATH and a folder in the place
# of /proc. Covers: a Mac; Linux and Windows, whose Git Bash has a /proc of its own; and
# a machine that answers nothing, whose row goes on. Run by `make test-tools`.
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
  machdep.cpu.brand_string) echo "Apple M1 (Virtual)" ;;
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

# It is the first thing a row does, beside its clock.
steps="$(yq -r '.runs.steps[:2] | .[].run' "$here/action.yml")"
case "$steps" in *start_clock.sh*machine.sh*) ;; *) fail "row-setup does not start with the clock and this line: $steps" ;; esac
echo "ok: row-setup prints it at its start"

echo "machine_test: all cases pass"
