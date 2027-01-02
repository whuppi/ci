# shellcheck shell=bash
# The time limits of the x86sim scripts. The measured times they are set against, on a
# hosted Linux runner of four processors: the runtime download and unpack 344 to 579
# seconds, the translation 41 to 123, the first boot to the home screen 89 (iOS 27.2) to
# 355 seconds (26.3.1).
: "${X86SIM_COMMAND_LIMIT:=120}"      # seconds a short x86sim command may run
: "${X86SIM_INSTALL_LIMIT:=900}"      # seconds the release may take to unpack itself
: "${X86SIM_FETCH_LIMIT:=5400}"       # seconds a runtime may take to download and unpack
: "${X86SIM_TRANSLATE_LIMIT:=3600}"   # seconds the runtime's code may take to be translated ahead
: "${X86SIM_BOOT_LIMIT:=900}"         # seconds a device may take to reach its home screen
: "${X86SIM_TRANSLATOR_LIMIT:=600}"   # seconds one fetch or push of the translator library may take
: "${X86SIM_TESTS_LIMIT:=900}"        # seconds the translator's own tests may take when it is built
