# shellcheck shell=bash
# The limits more than one script of this folder reads: the boot limit and its
# pause (emulator.sh and windows_emulator.sh), the limit of one adb call (every
# script that makes one) and the waits emulator.sh widens for a phone with no
# accelerator, which settle.sh and browser_page.sh read; each of these scripts
# has this file sourced beside it. Every other limit of a script is declared in
# its own block.
: "${ANDROID_EMULATOR_BOOT_LIMIT:=600}"     # seconds the emulator may take to report boot_completed
: "${ANDROID_EMULATOR_BOOT_PAUSE:=2}"       # seconds between looks for boot_completed
: "${ANDROID_EMULATOR_ADB_LIMIT:=20}"       # one adb call; a device that does not answer is ended here
: "${ANDROID_EMULATOR_SETTLE_LIMIT:=300}"   # the services, settings and package manager answer
: "${ANDROID_EMULATOR_IDLE_LIMIT:=300}"     # the broadcasts the boot set off are delivered
: "${ANDROID_EMULATOR_FOCUS_LIMIT:=120}"    # a window has the input focus
: "${ANDROID_EMULATOR_PAGE_LIMIT:=300}"     # seconds the browser may take to load a page; a test program gives its own page 180
