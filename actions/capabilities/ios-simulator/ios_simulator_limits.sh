# shellcheck shell=bash
# The time limit the ios-simulator scripts share: a short simctl or disk command
# may run this long. install_runtime.sh and boot_runtimes.sh source this file
# beside them; every other limit of a script is declared in its own block.
: "${IOS_SIMULATOR_COMMAND_LIMIT:=120}"   # seconds a short simctl or disk command may run
