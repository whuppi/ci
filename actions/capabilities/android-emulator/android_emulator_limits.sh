# shellcheck shell=bash
# The limits emulator.sh and windows_emulator.sh both read; each sources this
# file beside itself. Every other limit of a script is declared in its own block.
: "${ANDROID_EMULATOR_BOOT_LIMIT:=600}"   # seconds the emulator may take to report boot_completed
: "${ANDROID_EMULATOR_BOOT_PAUSE:=2}"     # seconds between looks for boot_completed
: "${ANDROID_EMULATOR_ADB_LIMIT:=20}"     # one adb call; a device that does not answer is ended here
: "${ANDROID_EMULATOR_SETTLE_LIMIT:=300}" # the device answers and takes what is asked of it, after its boot
: "${ANDROID_EMULATOR_SETTLE_PAUSE:=1}"   # seconds between looks in that wait
