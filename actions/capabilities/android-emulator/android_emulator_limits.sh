# shellcheck shell=bash
# The boot limit and its pause, read by emulator.sh and windows_emulator.sh
# alike; each sources this file beside itself. Every other limit of a script is
# declared in its own block.
: "${ANDROID_EMULATOR_BOOT_LIMIT:=600}"   # seconds the emulator may take to report boot_completed
: "${ANDROID_EMULATOR_BOOT_PAUSE:=2}"     # seconds between looks for boot_completed
