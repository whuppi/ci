# shellcheck shell=bash
# The limits more than one script of this folder reads: the boot limit and its
# pause (emulator.sh and windows_emulator.sh) and the limit of one adb call
# (emulator.sh and browser_page.sh); each sources this file beside itself. Every
# other limit of a script is declared in its own block.
: "${ANDROID_EMULATOR_BOOT_LIMIT:=600}"   # seconds the emulator may take to report boot_completed
: "${ANDROID_EMULATOR_BOOT_PAUSE:=2}"     # seconds between looks for boot_completed
: "${ANDROID_EMULATOR_ADB_LIMIT:=20}"     # one adb call; a device that does not answer is ended here
