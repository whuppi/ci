# shellcheck shell=bash
# The host's side of the arm64 machine's screen: reims-vgpu's graphics device, which gives
# the guest Metal and is drawn here by Mesa's lavapipe, Vulkan on the processors, since a
# hosted runner has no graphics card.
#
# Source it after macos_vm_lib.sh.
#
#   screen_icd             prints the file that names lavapipe to Vulkan's loader; status
#                          1 when Mesa's lavapipe is not installed
#   screen_device <image folder>
#                          adds the device to VM_ARGS and sets what the emulator reads
#                          from its environment; boot_arm64.sh calls it
#
# The device refuses a Linux before 7.2, where it cannot share the guest's memory with a
# graphics card. REIMS_VGPU_LINUX_FLOOR=cpu, which the QEMU of our fork branch reads, lifts
# that floor and in exchange refuses every Vulkan device that is not drawn on the
# processor. VK_DRIVER_FILES offers the loader lavapipe alone, so no other driver of the
# host is even asked. REIMS_VGPU_WINDOW=0 opens no window on the host: the display has the
# size named here and no other mode. Fewer points are less to draw on four processors.
#
# Overrides:
#   MACOS_VM_SCREEN_SIZE   the display's size (default 1024x768)
#   MACOS_VM_ICD_DIR       for the offline test: the folder of Vulkan's driver files
#                          (default /usr/share/vulkan/icd.d)

screen_icd() {
  local file
  file="$(find "${MACOS_VM_ICD_DIR:-/usr/share/vulkan/icd.d}" -name 'lvp_icd*.json' 2>/dev/null | sort | sed -n 1p)"
  [ -n "$file" ] || return 1
  printf '%s' "$file"
}

screen_device() {
  local image="$1" icd
  grep -a REIMS_VGPU_LINUX_FLOOR "$image/qemu-system-aarch64" > /dev/null ||
    vm_fail "the emulator in $image does not read REIMS_VGPU_LINUX_FLOOR, so it is older than the screen; build its archive anew from the pins of tool/versions.env (build_arm64_emulator.sh)"
  icd="$(screen_icd)" || vm_fail "Mesa's lavapipe is not installed, so nothing can draw the screen; prepare_screen.sh installs it"
  VM_ARGS+=(-device "reims-graphics-pci,resolution=${MACOS_VM_SCREEN_SIZE:-1024x768}")
  export REIMS_VGPU_WINDOW=0 REIMS_VGPU_LOG=info REIMS_VGPU_LINUX_FLOOR=cpu VK_DRIVER_FILES="$icd"
  # The guest's half of the device is in the kernel additions.
  export MACOS_VM_ARM64_BUNDLE=true
}
