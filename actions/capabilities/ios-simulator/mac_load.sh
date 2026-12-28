# shellcheck shell=bash
# Prints the booted devices and the load of the Mac, for a step that a slow
# simulator failed. Sourced, never run, by a script that has sourced
# ios_simulator_limits.sh and capability_lib.sh or page_lib.sh before it.

# mac_load: each part is printed whether or not the one before it could be read.
mac_load() {
  echo "::group::the booted devices and the load of the Mac"
  bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list devices booted || true
  uptime || true
  echo "::endgroup::"
}
