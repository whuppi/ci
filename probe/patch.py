"""Changes the probe's own checkout of ci for one variant, and fails on a line it cannot find.

Usage: python3 patch.py <tree> asis|cores2|held|plain
Every variant gets the machine's serial and CPU-reset logs and the sampler's port opened.
The row variants also get the guest's sampler and a line before each stage; `cores2` and
`held` change one more thing.
"""

import sys

tree, variant = sys.argv[1], sys.argv[2]
if variant not in ("asis", "cores2", "held", "plain", "fixed"):
    sys.exit(f"probe: no variant {variant!r}")


def change(path, old, new):
    full = f"{tree}/{path}"
    text = open(full).read()
    found = text.count(old)
    if found != 1:
        sys.exit(f"probe: {path}: {found} matches of {old!r}, 1 expected")
    open(full, "w").write(text.replace(old, new))
    print(f"probe: changed {path}: {old.strip()[:60]!r}")


vm = "actions/capabilities/macos-vm"
monitor = '-monitor "unix:$vm/monitor,server,nowait"'
change(f"{vm}/macos_vm_lib.sh", monitor, monitor + ' -serial "file:$vm/serial.log" -d cpu_reset -D "$vm/reset.log"')

# The way from the machine to the runner is closed but for named ports; the sampler's is one here.
closing = 'VM_NET_GROUP="$(bash "$here/../../../tool/ci/close_host.sh"'
change(f"{vm}/boot_macos_vm.sh", closing, "phone_ports+=(8765)\n" + closing)

if variant != "plain":
    darwin = '[ "$(uname -s)" = Darwin ] || die "guest_macos_setup.sh sets up the macOS guest, and this is $(uname -s)"\n'
    change(f"{vm}/guest_macos_setup.sh", darwin, darwin + 'bash /Users/runner/ci/probe/sampler.sh install || die "the probe\'s sampler did not install"\n')
    row = f"{vm}/run_row_in_macos_vm.sh"
    stage = 'echo "probe: stage %s at $(date -u +%%H:%%M:%%S)"\n'
    adb = '  bash "$CI_TOOL_ROOT/actions/capabilities/android-emulator/adb_start.sh" || code=1\n'
    emulator = '  if [ "$code" -eq 0 ]; then\n    INPUTS_ENV_FILE=/Users/runner/phone-env.sh'
    change(row, adb, "  " + stage % "adb" + adb + "  " + stage % "adb done")
    change(row, emulator, "  " + stage % "emulator" + emulator)

# Every variant of this probe records the phone from its first boot, and takes its reports
# before every stop: all logcat buffers, dropbox, /data/anr, tombstones, and whether the
# image's framework knows ro.hw_timeout_multiplier.
emu = "actions/capabilities/android-emulator/emulator.sh"
launched = '    if [ -n "${SNAP_FLAG:-}" ]; then launch "$SNAP_FLAG"; else launch; fi\n'
change(emu, launched, launched +
       '    mkdir -p test-results\n'
       '    nohup bash -c "$ADB -s $SERIAL wait-for-device; exec $ADB -s $SERIAL logcat -b all -v threadtime" > test-results/android-logcat-boot.log 2>&1 &\n')
stopping = 'stop() {\n'
change(emu, stopping, stopping +
       '  probe_reports\n')
change(emu, '# Stops the emulator and waits for its process, so a snapshot save finishes.\n', '''probe_reports() {
  local out=test-results/android-reports
  [ -e "$out/done" ] && return 0
  mkdir -p "$out"
  adb_ shell dumpsys dropbox --print > "$out/dropbox.txt" 2>&1 || true
  adb_ root > /dev/null 2>&1 || true
  sleep 5
  adb_ shell 'ls -l /data/anr /data/tombstones' > "$out/ls.txt" 2>&1 || true
  adb_ pull /data/anr "$out/anr" > /dev/null 2>&1 || true
  adb_ pull /data/tombstones "$out/tombstones" > /dev/null 2>&1 || true
  adb_ shell getprop > "$out/getprop.txt" 2>&1 || true
  echo "probe: the phone has $(adb_out shell nproc 2>/dev/null | tr -d '\\r') processors and $(adb_out shell grep MemTotal /proc/meminfo 2>/dev/null | tr -d '\\r')"
  adb_ pull /system/framework/framework.jar "$out/framework.jar" > /dev/null 2>&1 &&
    echo "probe: framework.jar names ro.hw_timeout_multiplier $(unzip -p "$out/framework.jar" 'classes*.dex' | grep -a -c 'ro.hw_timeout_multiplier') times"
  rm -f "$out/framework.jar"
  grep -a -h 'WATCHDOG\\|lowmemorykiller\\|Fatal signal\\|FATAL EXCEPTION\\|Service crashed\\|Exit zygote\\|system_server' test-results/android-logcat-boot.log | head -60
  : > "$out/done"
}

# Stops the emulator and waits for its process, so a snapshot save finishes.
''')

if variant == "cores2":
    change("actions/capabilities/android-emulator/emulator.sh",
           '-avd test ${accel_words[@]+"${accel_words[@]}"}',
           '-avd test ${accel_words[@]+"${accel_words[@]}"} -cores 2')

if variant == "fixed":
    # The one change under test: the setup ends only a setup assistant of the row's own user.
    setup = f"{vm}/guest_macos_setup.sh"
    change(setup, 'if pgrep -x "Setup Assistant"', 'if pgrep -u "$(id -u)" -x "Setup Assistant"')
    change(setup, 'sudo pkill -x "Setup Assistant"', 'sudo pkill -u "$(id -u)" -x "Setup Assistant"')

if variant == "held":
    change(f"{vm}/run_row_in_macos_vm.sh",
           'if [ "${ROW_IOS_SIMULATOR:-false}" = true ]; then vm_hold; fi',
           "vm_hold")
