#!/usr/bin/env bash
# Boots the row's iPhone on x86Sim, names it for the row as a simulator, and proves Safari.
#
# After install_x86sim.sh. In order:
#   1. the runtime: the version of the row (x86sim_runtimes.sh), looked up in x86Sim's
#      catalogue and fetched from Apple; for iOS 26 x86Sim also builds the shared cache.
#      A runtime comes through Apple's own channel and is not pinned by this repository.
#   2. the row's phone, a device of the row's model: its code translated ahead, booted to its
#      home screen, stopped and booted again; the row gets the second start. The first boot
#      of a device renders its wallpaper snapshots (x86Sim's docs/reference/USAGE.md: that
#      boot renders and saves one, later boots do not), work that keeps the runner busy for
#      minutes after the home screen is up. A boot that does not get there is tried once
#      more: a first boot after the translation can hang. Nothing of x86Sim's freezes a
#      device that is in no pool. The time the second boot began is written to
#      second-boot in the state folder, for a reader of the phone's logs;
#   3. a program named xcrun on the row's PATH (xcrun_stub.sh), and the values the
#      ios-simulator capability gives a row, under its names: IOS_SIMULATOR_UDID,
#      _RUNTIME, _VERSION, _BUILD, _DEVELOPER_DIR (empty, there is no Xcode) and _EVIDENCE;
#      and what the checks need in place of a Mac's programs: IOS_SIMULATOR_PLISTBUDDY
#      (plistbuddy_stub.sh), PHONE_PS and LOST_PAGE_PS (phone_ps_stub.sh), and
#      LOST_PAGE_SIGNAL=KILL and LOST_PAGE_REPORT (x86sim_lost_page.sh);
#   4. prove_safari_page.sh of ios-simulator: Safari has loaded a page before the row runs;
#   5. check_translator.sh: what those processes have mapped is the pinned translator.
#
# Nothing here reads a Mac. There is no quiet-simulator step, and a failed row is not
# followed by a report of how its page was lost: only the phone browser check names a
# lost page, through x86sim_lost_page.sh.
#
# In the environment:
#   INPUTS_RUNTIME   the row's ios-simulator-runtime, empty for the newest
#   INPUTS_MODEL     the row's ios-simulator-model
#   GITHUB_WORKSPACE the folder whose test-results/ gets the evidence of a lost page
#
# Overrides for the offline test (boot_x86sim_test.sh); each default is what a runner
# uses:
#   X86SIM_TMP       the folder of the state folder (default RUNNER_TEMP)
#   X86SIM_PROVE     the script that proves the page (default ios-simulator's)
#   X86SIM_LOADAVG   the file the host's load is read from (default /proc/loadavg)
#
# Result: when RESULT_FILE names a file, it gets udid, ios and build.
#
# Usage: INPUTS_RUNTIME=27.2 INPUTS_MODEL='iPhone 17 Pro' boot_x86sim.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/x86sim_limits.sh"
source "$here/x86sim_runtimes.sh"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"
source "$CI_ROOT/tool/versions.env"
export BOUNDED_SUBJECT=x86sim

die() {
  echo "::error::x86sim: $*" >&2
  exit 1
}

state="${X86SIM_TMP:-${RUNNER_TEMP:?}}/x86sim"
x86sim="$state/bin/x86sim"
[ -x "$x86sim" ] || die "x86Sim is not installed in $state; install_x86sim.sh did not run"
export X86SIM_DATA="$state/data" X86SIM_CACHE="$state/cache"

runtime="$(x86sim_runtime "${INPUTS_RUNTIME:-}")" || exit 1
model="${INPUTS_MODEL:-}"
[ -n "$model" ] || die "runtime $runtime needs a device model, the input model is empty"

# short <what> <command...>: a command of x86Sim that must end soon, and well.
short() {
  local what="$1"
  shift
  bounded "$X86SIM_COMMAND_LIMIT" "$x86sim" "$@" || die "$what failed"
}

# phase <what>: a line with the seconds since the script began, so a slow run says where.
phase() {
  echo "x86sim: after ${SECONDS}s: $1"
}

phase "looking up iOS $runtime"
catalogue="$state/catalogue.json"
bounded_out "$X86SIM_COMMAND_LIMIT" "$x86sim" runtime list all --json > "$catalogue" || die "x86Sim's catalogue of runtimes could not be read"
build="$(jq -r --arg v "$runtime" '[.runtimes[] | select(.platform == "ios" and .version == $v and .beta == false and .alt_of == "")][0].build // ""' "$catalogue")"
[ -n "$build" ] || die "x86Sim's catalogue has no iOS $runtime; its iOS versions: $(jq -r '[.runtimes[] | select(.platform == "ios") | .version] | unique | join(", ")' "$catalogue")"

phase "fetching iOS $runtime ($build) from Apple"
bounded "$X86SIM_FETCH_LIMIT" "$x86sim" runtime fetch "$build" || die "iOS $runtime ($build) could not be fetched"

phone=row-phone
phase "creating the row's phone, $model"
short "creating the $model on iOS $runtime" device create --model "$model" --os "$build" "$phone"
phase "translating the runtime's code ahead"
bounded "$X86SIM_TRANSLATE_LIMIT" "$x86sim" aot --device "$phone" update || die "the translation of iOS $runtime failed"
short "setting the fidelity" fidelity "$phone" fast

start_phone() {
  "$x86sim" start "$phone" --wait 120 && "$x86sim" --phone "$phone" wait home "$X86SIM_BOOT_LIMIT"
}
# boot <which>: one boot to the home screen, and once more when it does not get there.
boot() {
  local which="$1" began=$SECONDS
  phase "the $which boot"
  if ! bounded "$X86SIM_BOOT_LIMIT" start_phone; then
    echo "::warning::x86sim: the $which boot did not reach the home screen; stopping the device and booting it once more"
    bounded "$X86SIM_COMMAND_LIMIT" "$x86sim" stop "$phone" || true
    bounded "$X86SIM_BOOT_LIMIT" start_phone ||
      die "iOS $runtime did not reach its home screen on the $which boot in $X86SIM_BOOT_LIMIT seconds, twice"
  fi
  echo "x86sim: the $which boot took $((SECONDS - began))s"
}
boot first
short "stopping the device after its first boot" stop "$phone"
date '+%Y-%m-%d %H:%M:%S' > "$state/second-boot"
boot second

devices="$(bounded_out "$X86SIM_COMMAND_LIMIT" "$x86sim" tool xcrun simctl list devices -j)" || die "x86Sim did not list its devices"
udid="$(jq -r --arg n "$phone" '[.devices[][] | select(.name == $n) | .udid][0] // ""' <<< "$devices")"
[ -n "$udid" ] || die "the list of devices has no $phone"

# wrapper <file> <script>: a program that runs a stub of this folder for the row's phone.
wrapper() {
  {
    echo '#!/usr/bin/env bash'
    printf 'export X86SIM_DATA=%q X86SIM_CACHE=%q\n' "$X86SIM_DATA" "$X86SIM_CACHE"
    printf 'export XCRUN_X86SIM_BIN=%q XCRUN_X86SIM_PHONE=%q XCRUN_X86SIM_UDID=%q\n' "$x86sim" "$phone" "$udid"
    printf 'exec bash %q "$@"\n' "$here/$2"
  } > "$1"
  chmod +x "$1"
}
# Only xcrun goes on PATH: the others are named to the scripts by their own values, and a
# program called ps there would take the place of the runner's.
stub="$state/stub"
tools="$state/tools"
mkdir -p "$stub" "$tools"
wrapper "$stub/xcrun" xcrun_stub.sh
wrapper "$tools/phone-ps" phone_ps_stub.sh
wrapper "$tools/plistbuddy" plistbuddy_stub.sh
wrapper "$tools/lost-page" x86sim_lost_page.sh

env_file="$(run_env_file)" || die "RUNNER_TEMP names no folder, so the row has no env file"
{
  printf 'export PATH=%q:"$PATH"\n' "$stub"
  printf 'export IOS_SIMULATOR_UDID=%q\n' "$udid"
  printf 'export IOS_SIMULATOR_RUNTIME=%q\n' "${INPUTS_RUNTIME:-newest}"
  printf 'export IOS_SIMULATOR_VERSION=%q\n' "$runtime"
  printf 'export IOS_SIMULATOR_BUILD=%q\n' "$build"
  printf "export IOS_SIMULATOR_DEVELOPER_DIR=''\n"
  printf 'export IOS_SIMULATOR_EVIDENCE=%q\n' "${GITHUB_WORKSPACE:-$PWD}/test-results"
  printf 'export IOS_SIMULATOR_PLISTBUDDY=%q\n' "$tools/plistbuddy"
  printf 'export PHONE_PS=%q\nexport LOST_PAGE_PS=%q\n' "$tools/phone-ps" "$tools/phone-ps"
  # The lost-page check ends Safari's page process with SEGV by default, for the crash
  # report a Mac may write. x86Sim writes none, and its translator handles SEGV for its
  # own ends, so the check ends the process with KILL, as it does on a developer's Mac.
  echo 'export LOST_PAGE_SIGNAL=KILL'
  # iOS 26 logs no texts here; x86sim_lost_page.sh says what stands in.
  printf 'export LOST_PAGE_REPORT=%q\n' "$tools/lost-page"
} >> "$env_file"

write_result udid "$udid"
write_result ios "$runtime"
write_result build "$build"

echo "x86sim: the host's load before the Safari proof: $(cut -d' ' -f1-3 "${X86SIM_LOADAVG:-/proc/loadavg}") on $(getconf _NPROCESSORS_ONLN) processors"
phase "proving that Safari loads a page"
PATH="$stub:$PATH" IOS_SIMULATOR_UDID="$udid" bash "${X86SIM_PROVE:-$here/../ios-simulator/prove_safari_page.sh}" ||
  die "Safari on iOS $runtime did not load a page"

# The page is up, so the processes that translate it run: they must have the pinned library.
bash "$here/check_translator.sh" || die "the translator that runs is not the pinned one"

phase "ready"
echo "x86sim: iOS $runtime by x86Sim $X86SIM_VERSION on Linux, not Apple's simulator on a Mac"
