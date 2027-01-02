#!/usr/bin/env bash
# Proves judge_hardware.sh offline: uname is a stub, a folder stands in for /proc, and
# the table of places is the test's own. Covers: a processor with what the machine needs
# passes; one without it is red and names the machine, the flag and the processor; a row
# that boots a machine by its key is judged by that key's machines; a level is its
# flags; a row with no machine and a system that boots none are not judged. Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin" "$dir/proc"
printf '#!/bin/sh\necho "${SYSTEM:-Linux}"\n' > "$dir/bin/uname"
chmod +x "$dir/bin/uname"
cat > "$dir/places.json" <<'JSON'
{"levels": {"x86-64-v3": ["avx2"], "x86-64-v4": ["avx512f", "avx512bw"]},
 "processors": {"EPYC 9V45": {"match": "9V45", "maker": "amd"}, "Xeon 8370C": {"match": "8370C", "maker": "intel"}},
 "pace": {"slow_from": 1.5,
   "arm": {"EPYC 9V45": {"parts": {"a": 1.0, "b": 1.1}}, "Xeon 8370C": {"parts": {"a": 2.0, "b": 11.0}}},
   "sim": {"EPYC 9V45": {"parts": {"a": 1.0}}}},
 "pace_by_key": {"x86sim": "sim"},
 "machines": {
   "mac-26": {"keys": {"macos-vm": "arm64"}, "musts": {"has": ["avx2"]}, "pace": "arm"},
   "mac-wide": {"keys": {"macos-vm": "wide"}, "musts": {"has": ["x86-64-v4"]}},
   "mac-15-intel": {"keys": {"macos-vm": "x64"}}}}
JSON
# cpu <flags> [<name> <vendor>]
cpu() { printf 'vendor_id\t: %s\nmodel name\t: %s\nflags\t\t: %s\n' "${3:-}" "${2:-Test CPU 1}" "$1" > "$dir/proc/cpuinfo"; }

# run <expected exit> <text of the output> [VAR=value...]
run() {
  local want="$1" text="$2" got=0
  shift 2
  : > "$dir/result"
  env -u ROW_VIRTUAL_MAC -u ROW_MACOS_VM -u ROW_HARDWARE -u ROW_HARDWARE_PREFER -u ROW_X86SIM -u ROW_DRAW -u ROW_DRAWS -u ROW_FOUND RESULT_FILE="$dir/result" PATH="$dir/bin:$PATH" PLACES_FILE="$dir/places.json" MACHINE_PROC="$dir/proc" "$@" \
    bash "$here/judge_hardware.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want"; }
  if [ -z "$text" ]; then
    [ ! -s "$dir/out" ] || { cat "$dir/out" >&2; fail "it said something for a runner it does not judge"; }
  else
    grep -F -- "$text" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "no: $text"; }
  fi
}

cpu "fpu avx avx2 bmi1"
run 0 "the machine mac-26 needs has=avx2: met" ROW_VIRTUAL_MAC=mac-26 ROW_MACOS_VM=arm64
ok "a processor with what the machine needs passes"
run 0 "the machine macos-vm arm64 needs has=avx2: met" ROW_MACOS_VM=arm64
ok "a row that boots a machine by its key is judged by that key's machines"
cpu "fpu avx bmi1"
run 1 "the machine mac-26 needs has=avx2: not met; this runner is Test CPU 1" ROW_VIRTUAL_MAC=mac-26
ok "a processor without it is red, and the machine, the flag and the processor are named"
run 1 "needs has=avx2: not met" ROW_MACOS_VM=arm64
cpu "fpu avx2 avx512f"
run 1 "the machine mac-wide needs has=x86-64-v4: not met" ROW_VIRTUAL_MAC=mac-wide
ok "a level is its flags"
run 0 "" ROW_VIRTUAL_MAC=mac-15-intel ROW_MACOS_VM=x64
run 0 "" ROW_MACOS_VM=
run 0 "" SYSTEM=Darwin ROW_VIRTUAL_MAC=mac-26
ok "a machine that needs nothing, a row with no machine and a Mac are not judged"
# ── what the row asks ─────────────────────────────────────────────────
amd="AMD EPYC 9V45 96-Core Processor"
intel="Intel(R) Xeon(R) Platinum 8370C CPU @ 2.80GHz"
cpu "avx2 avx512f avx512bw" "$amd" AuthenticAMD
run 0 "the row asks maker=amd speed=fast has=x86-64-v4 model=EPYC_9V45|7763: met" ROW_VIRTUAL_MAC=mac-26 "ROW_HARDWARE=maker=amd speed=fast has=x86-64-v4 model=EPYC_9V45|7763"
ok "an ask whose every trait holds is met: maker, speed by the machine's place, a level and a model"
run 1 "the row asks maker=intel: not met; this runner is $amd" "ROW_HARDWARE=maker=intel"
run 1 "not met" "ROW_HARDWARE=lacks=avx512f"
run 1 "not met" "ROW_HARDWARE=model=8370C"
run 1 "not met" ROW_VIRTUAL_MAC=mac-26 "ROW_HARDWARE=speed=slow"
ok "one trait that does not hold is red, and the processor is named"
cpu "avx2" "$intel" GenuineIntel
run 0 "met" ROW_VIRTUAL_MAC=mac-26 "ROW_HARDWARE=speed=slow maker=intel model=Xeon_8370C has=x86-64-v3"
run 1 "not met" ROW_VIRTUAL_MAC=mac-26 "ROW_HARDWARE=speed=fast"
run 1 "not met" ROW_X86SIM=true "ROW_HARDWARE=speed=slow"
run 1 "not met" "ROW_HARDWARE=speed=slow"
ok "a processor not measured in the row's place meets no speed, and a model may be named as the table names it"
run 0 "the row wishes speed=fast: not met; it runs here" ROW_VIRTUAL_MAC=mac-26 "ROW_HARDWARE_PREFER=speed=fast"
run 0 "the row wishes maker=intel: met" "ROW_HARDWARE_PREFER=maker=intel"
ok "a wish is said and never makes a row red"
run 1 "is no trait of hardware" "ROW_HARDWARE=colour=red"
cat > "$dir/bin/sysctl" <<'STUB'
#!/bin/sh
case "$*" in
  *brand_string*) echo "Apple M1" ;;
  *vendor*) exit 1 ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$dir/bin/sysctl"
run 1 "the row asks maker=intel: not met; this runner is Apple M1" SYSTEM=Darwin "ROW_HARDWARE=maker=intel"
ok "a Mac of another kind meets no maker"
# ── a drawn row ───────────────────────────────────────────────────────
result() { grep -Fx -- "$1" "$dir/result" > /dev/null || { cat "$dir/result" >&2; fail "result lacks $1"; }; }
cpu "avx2" "$intel" GenuineIntel
run 0 "Gave the runner back; draw 2 of 6 takes the row" ROW_DRAW=1 ROW_DRAWS=6 "ROW_HARDWARE=maker=amd"
result "gave-back=true"
result "found=$intel"
ok "a draw before the last that does not fit gives its runner back, and the row goes on"
run 0 "draw 2 of 6" ROW_DRAW=1 ROW_DRAWS=6 "ROW_HARDWARE_PREFER=maker=amd"
result "gave-back=true"
run 0 "the row wishes maker=amd: not met; it runs here" ROW_DRAW=2 ROW_DRAWS=6 "ROW_HARDWARE_PREFER=maker=amd"
result "gave-back=false"
ok "a wish is wanted of the first draw alone"
run 0 "draw 3 of 6" ROW_DRAW=2 ROW_DRAWS=6 ROW_VIRTUAL_MAC=mac-wide "ROW_HARDWARE=maker=intel"
result "gave-back=true"
ok "a runner that cannot run the machine is given back too"
run 0 "the row asks maker=intel: met" ROW_DRAW=1 ROW_DRAWS=6 "ROW_HARDWARE=maker=intel" ROW_FOUND=x
result "gave-back=false"
result "found=x, $intel"
run 1 "the row asks maker=amd; 6 draws found EPYC A, EPYC B, $intel. Run this job again" ROW_DRAW=6 ROW_DRAWS=6 "ROW_HARDWARE=maker=amd" "ROW_FOUND=EPYC A, EPYC B"
ok "the last draw is red on an unmet must, naming every processor the draws found"
run 0 "the row wishes maker=amd: not met; it runs here" ROW_DRAW=2 ROW_DRAWS=2 "ROW_HARDWARE_PREFER=maker=amd"
ok "the last draw of a wish runs on what came"
run 1 "draw 1 of 6 asks nothing of the processor" ROW_DRAW=1 ROW_DRAWS=6
! grep -q '^gave-back=' "$dir/result" || fail "a lost ask was answered"
ok "a drawn row whose ask did not arrive is red and says nothing of the runner"
echo "judge_hardware_test: all cases pass"
