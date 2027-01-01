# shellcheck shell=bash
# The time limits and pauses the macos-vm scripts share; every other limit of a script is
# declared in its own block. macos_vm_lib.sh sources it. The numbers fit the x64 machine;
# action.yml gives larger ones for the arm64 machine, whose code is translated.
: "${MACOS_VM_LOGIN_LIMIT:=900}"      # seconds the guest may take to answer ssh
: "${MACOS_VM_LOGIN_PAUSE:=10}"       # seconds between two tries of ssh
: "${MACOS_VM_TRY_LIMIT:=40}"         # seconds one short command over ssh may take
: "${MACOS_VM_LOST_LIMIT:=120}"       # seconds without an answer until a connection is lost
: "${MACOS_VM_END_LIMIT:=300}"        # seconds a guest may take to shut down
: "${MACOS_VM_START_PAUSE:=3}"        # seconds qemu gets to refuse its arguments
: "${MACOS_VM_MEMORY_PAUSE:=5}"       # seconds between two looks at the host's memory
: "${MACOS_VM_MENU_PAUSE:=12}"        # seconds until the boot menu takes a key
: "${MACOS_VM_RECOVERY_PAUSE:=200}"   # seconds until the recovery system shows its window
: "${MACOS_VM_TERMINAL_PAUSE:=25}"    # seconds until the terminal takes keys
