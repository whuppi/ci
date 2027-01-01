# shellcheck shell=bash
# The time limits of the x86sim scripts. The measured times they are set against, on a
# hosted Linux runner of four processors: the runtime download and unpack 493 to 579
# seconds, translation and first boot 149 (iOS 27.2) to 406 seconds (26.5), a boot from
# the saved device 37 to 61.
: "${X86SIM_COMMAND_LIMIT:=120}"      # seconds a short x86sim command may run
: "${X86SIM_INSTALL_LIMIT:=900}"      # seconds the release may take to unpack itself
: "${X86SIM_FETCH_LIMIT:=5400}"       # seconds a runtime may take to download and unpack
: "${X86SIM_TRANSLATE_LIMIT:=3600}"   # seconds the runtime's code may take to be translated ahead
: "${X86SIM_BOOT_LIMIT:=900}"         # seconds a device may take to reach its home screen
: "${X86SIM_SAVE_LIMIT:=900}"         # seconds the booted device may take to be stopped and saved
: "${X86SIM_POOL_LIMIT:=1200}"        # seconds the device of the pool may take to be made and booted
