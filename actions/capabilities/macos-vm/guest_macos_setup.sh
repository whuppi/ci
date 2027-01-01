#!/usr/bin/env bash
# Sets up, inside the macOS virtual machine, what a row's keys ask for, and writes the
# env file the row's target runs with.
#
# run_row_in_macos_vm.sh calls it twice: with --check on the host, before anything is
# copied, and in the guest, in the copied workspace. It runs the scripts the host's
# capabilities run, with the pins of tool/versions.env and the package's own, each as a
# hosted Mac would run it: RUNNER_OS=macOS, the guest's RUNNER_ARCH and folders of the
# guest. What a script hands on by write_result lands in run-env.sh, as on a runner.
#
#   fvm, fvm-floor   fvm.sh tool, sdk and floor
#   rust             rustup-init, then rust.sh toolchain (rust-targets), revisions
#                    (rust-vendor-paths), target-dir (rust-target-dir-file) and cargo-env
#   java             Microsoft's OpenJDK 17, the build actions/capabilities/java asks for
#   registry-cache   the pinned oras (registry-cache/ensure_oras.sh: a failed install warns)
#                    and a python3 that runs. No token comes into the guest, and the row's
#                    own cache family is neither restored nor saved here
#   a Podfile in the project, or ios-simulator
#                    CocoaPods (guest_cocoapods.sh), when the system has no pod
#   chrome, firefox  their install scripts; a major version is the package's floor
#   safari           remote automation switched on, as the safari capability does, and
#                    safari/safari_launch.c built as SAFARI_EXECUTABLE, which a test program
#                    starts in safaridriver's place: the driver takes longer to listen in a
#                    busy guest than a test waits
#   fat-volume       make_volume.sh
#   android-emulator the Android command line tools, the phone's address and a JDK. The phone
#                    itself runs on the Linux host under KVM (run_row_in_macos_vm.sh), with
#                    its keys api-level, android-emulator-* and hw-accel
#   no android-emulator   the image's Android SDK, when it has one, moved into the row
#                    user's home with ANDROID_HOME set, as a hosted Mac has one for
#                    every row
#   ios-simulator    install_runtime.sh, name_device.sh, the shared cache of the runtime's
#                    libraries, wait_simulator.sh,
#                    prove_safari_page.sh and lost_page.sh; it needs an Xcode in the image.
#                    A row with no ios-simulator-runtime gets the newest one the image has
#
# Every key of tool/row_keys.txt is served, or changes nothing in the guest, or is
# refused by name. The keys of a cache only save time: they are named in a line, nothing
# is restored or saved for them, and the row builds from nothing. A key this script does not know is refused as well.
#
# Input by environment:
#   ROW_<KEY>            the row's value of each key (upper case, _ for -); an unset one
#                        has the default of tool/row_keys.txt, so fvm is on
#   MACOS_VM_GUEST_DIR   the state folder in the guest (default ~/setup), which gets env.sh
# Overrides for the offline test: MACOS_VM_IMAGE_SDK, where the image keeps its Android
# SDK (default /Users/admin/android-sdk), and MACOS_VM_PLISTBUDDY (default
# /usr/libexec/PlistBuddy).
#
# Usage: guest_macos_setup.sh [--check]
: "${MACOS_VM_SAFARI_LISTEN_LIMIT:=120}"   # seconds safaridriver may take to listen, once a test program started it
: "${MACOS_VM_PHONE_CACHE_LIMIT:=900}"   # seconds simctl may take to list the devices, and then to build the shared cache of the phone's libraries
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
root="$(ci_root)"
capabilities="$root/actions/capabilities"

die() {
  echo "::error::macos-vm: $*" >&2
  exit 1
}

# value_of <key>: the row's value, else the key's default, empty for false.
value_of() {
  local var default value
  var="ROW_$(printf '%s' "$1" | tr 'a-z-' 'A-Z_')"
  default="$(awk -F'\t' -v k="$1" '{ sub(/^\+/, "", $1) } $1 == k { print $2 }' "$root/tool/row_keys.txt")"
  value="${!var-$default}"
  [ "$value" = false ] || printf '%s' "$value"
}

bad=""
saved=""
while IFS= read -r key; do
  value="$(value_of "$key")"
  [ -n "$value" ] || continue
  case "$key" in
    # What the guest serves.
    fvm | fvm-floor | java | chrome | firefox | safari | fat-volume) ;;
    rust | rust-vendor-paths | rust-targets | rust-target-dir-file) ;;
    ios-simulator | ios-simulator-model | ios-simulator-runtime) ;;
    # The phone's keys, which the host serves, and this machine itself with android-accel: none.
    android-emulator | android-emulator-* | android-accel | api-level | hw-accel | report-json) ;;
    # The row itself, and what the host does before or after the target.
    name | runner | class | portability | job_timeout_minutes | needs_key) ;;
    make | args | timeout_minutes | hung | unread | free-disk-space | label | virtual_mac | macos-vm | macos-vm-system | screen) ;;
    # The value keys of a cache or an emulator, which mean nothing without their own key.
    rust-cache-key | registry-cache-path) ;;
    # A Linux row's virtual display, which a Mac has no need of.
    headless-display) echo "macos-vm: headless-display is a Linux key, ignored on macOS" ;;
    # Caches that only save time.
    cache | gradle-cache | registry-cache) saved="$saved $key" ;;
    *) bad="$bad $key" ;;
  esac
done < <(awk -F'\t' '/^[ \t]*(#|$)/ { next } { sub(/^\+/, "", $1); print $1 }' "$root/tool/row_keys.txt")

[ -z "$bad" ] || die "these keys of the row do not work inside the macOS machine:$bad"
[ -z "$saved" ] || echo "macos-vm: no cache is restored or saved in the machine, the row builds from nothing:$saved"
case "${1:-}" in
  --check) exit 0 ;;  # passes: every key of the row is one the guest can serve
  "") ;;
  *) echo "usage: guest_macos_setup.sh [--check]" >&2; exit 2 ;;
esac

[ "$(uname -s)" = Darwin ] || die "guest_macos_setup.sh sets up the macOS guest, and this is $(uname -s)"
# The guest is the system the row claims, before anything is set up in it.
bash "$root/actions/row-setup/check_label.sh"
source "$root/tool/versions.env"
state="${MACOS_VM_GUEST_DIR:-$HOME/setup}"
rm -rf "${state:?}"
mkdir -p "$state/runner-temp" "$state/tool-cache"
case "$(uname -m)" in
  arm64) RUNNER_ARCH=ARM64 pin=MACOS_ARM64 rust_host=aarch64-apple-darwin jdk_arch=aarch64 ;;
  *) RUNNER_ARCH=X64 pin=MACOS_X64 rust_host=x86_64-apple-darwin jdk_arch=x64 ;;
esac
export RUNNER_ARCH RUNNER_OS=macOS RUNNER_TEMP="$state/runner-temp" RUNNER_TOOL_CACHE="$state/tool-cache"
export GITHUB_WORKSPACE="$PWD" CI=true GITHUB_ACTIONS=true
unset GITHUB_ENV GITHUB_PATH
results="$state/results.txt"
: > "$results"
export RESULT_FILE="$results"

env_file="$state/env.sh"
# add_line <text>: the target's shell and the rest of this script both get the line.
add_line() {
  printf '%s\n' "$1" >> "$env_file"
  eval "$1"
}
for name in RUNNER_OS RUNNER_ARCH RUNNER_TEMP RUNNER_TOOL_CACHE GITHUB_WORKSPACE; do
  printf 'export %s=%q\n' "$name" "${!name}" >> "$env_file"
done

result_of() {
  sed -n "s/^$1=//p" "$results" | tail -n 1
}

# pin_of <name>: the value of a pin, or a refusal that names it.
pin_of() {
  [ -n "${!1:-}" ] || die "tool/versions.env pins no $1, which the row needs in the macOS machine"
  printf '%s' "${!1}"
}

# floor_of <value of a browser's key>: the major version, empty for the pinned build.
floor_of() {
  [ "$1" = true ] || printf '%s' "$1"
}

if [ -n "$(value_of fvm)" ]; then
  echo "macos-vm: guest setup: fvm"
  bash "$capabilities/fvm/fvm.sh" tool
  add_line 'export PATH="/opt/fvm:$PATH"'
  add_line 'export FVM_CACHE_PATH="$HOME/.fvm_cache"'
  add_line 'export DART="fvm dart"'
  bash "$capabilities/fvm/fvm.sh" sdk < /dev/null
  if [ -n "$(value_of fvm-floor)" ]; then bash "$capabilities/fvm/fvm.sh" floor; fi
elif [ -n "$(value_of fvm-floor)" ]; then
  die "the row asks for fvm-floor and has fvm: false; the floor SDK is installed by fvm"
fi

if [ -n "$(value_of rust)" ]; then
  echo "macos-vm: guest setup: rust"
  sha="$(pin_of "RUSTUP_INIT_SHA256_$pin")"
  bash "$root/tool/fetch_verified.sh" \
    "https://static.rust-lang.org/rustup/archive/$RUSTUP_INIT_VERSION/$rust_host/rustup-init" "$sha" "$RUNNER_TEMP/rustup-init"
  chmod +x "$RUNNER_TEMP/rustup-init"
  "$RUNNER_TEMP/rustup-init" -y --default-toolchain none --profile minimal --no-modify-path
  add_line 'export PATH="$HOME/.cargo/bin:$PATH"'
  INPUTS_TARGETS="$(value_of rust-targets)" bash "$capabilities/rust/rust.sh" toolchain
  vendor="$(value_of rust-vendor-paths)"
  target_dir_file="$(value_of rust-target-dir-file)"
  if [ -n "$vendor" ]; then
    INPUTS_VENDOR_PATHS="$vendor" INPUTS_CACHE=false FAMILY="" bash "$capabilities/rust/rust.sh" revisions
  fi
  if [ -n "$target_dir_file" ]; then
    [ -n "$vendor" ] || die "the row has rust-target-dir-file and no rust-vendor-paths, so there is no target folder to name"
    INPUTS_VENDOR_PATHS="$vendor" INPUTS_TARGET_DIR_FILE="$target_dir_file" bash "$capabilities/rust/rust.sh" target-dir
  fi
  bash "$capabilities/rust/rust.sh" cargo-env
  add_line '. "$RUNNER_TEMP/cargo-env.sh"'
fi

if [ -n "$(value_of java)" ] || [ -n "$(value_of android-emulator)" ]; then
  echo "macos-vm: guest setup: java"
  version="$(pin_of JDK_VERSION)"
  sha="$(pin_of "JDK_SHA256_$pin")"
  bash "$root/tool/fetch_verified.sh" \
    "https://aka.ms/download-jdk/microsoft-jdk-$version-macos-$jdk_arch.tar.gz" "$sha" "$RUNNER_TEMP/jdk.tar.gz"
  mkdir -p "$state/jdk"
  tar -xzf "$RUNNER_TEMP/jdk.tar.gz" -C "$state/jdk"
  # The archive names its top folder after the build, so Java is looked up, never assumed.
  java_bin="$(find "$state/jdk" -path '*/Contents/Home/bin/java' | sed -n 1p)"
  [ -n "$java_bin" ] || die "the JDK's archive holds no Contents/Home/bin/java"
  add_line "export JAVA_HOME=$(printf '%q' "${java_bin%/bin/java}")"
  add_line 'export PATH="$JAVA_HOME/bin:$PATH"'
  "$JAVA_HOME/bin/java" -version
fi

if [ -n "$(value_of android-emulator)" ]; then
  echo "macos-vm: guest setup: android"
  # run_row_in_macos_vm.sh copied the host's command line tools here: they are Java and
  # run on both systems. Gradle fetches what else a build names, with the licences given.
  add_line 'export ANDROID_HOME="$HOME/android-sdk"'
  add_line 'export ANDROID_SDK_ROOT="$ANDROID_HOME"'
  add_line 'export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"'
  # With android-accel: none the phone is this machine's own, not one on the host.
  if [ "$(value_of android-accel)" != none ]; then add_line 'export ANDROID_SERIAL=10.0.2.2:5555'; fi
  level="$(value_of api-level)"
  add_line "export ANDROID_EMULATOR_LEVEL=$(printf '%q' "${level:-30}")"
  yes 2>/dev/null | sdkmanager --licenses > /dev/null 2>&1 || true
  sdkmanager platform-tools > /dev/null
  [ -x "$ANDROID_HOME/platform-tools/adb" ] || die "sdkmanager installed no adb"
  if [ "$(value_of android-accel)" = none ]; then
    INPUTS_API_LEVEL="${level:-30}" INPUTS_IMAGE="$(value_of android-emulator-image)" RESULT_FILE="" \
      bash "$capabilities/android-emulator/emulator_version.sh"
  fi
else
  # The image's SDK lies in the home of admin, which the row's user cannot read. Both homes
  # are on one volume, so the move costs nothing, whatever the SDK weighs.
  image_sdk="${MACOS_VM_IMAGE_SDK:-/Users/admin/android-sdk}"
  sdk="$HOME/android-sdk"
  if [ ! -e "$sdk" ] && sudo test -d "$image_sdk"; then
    sudo mv "$image_sdk" "$sdk" || die "the image's Android SDK could not be moved from $image_sdk to $sdk"
    sudo chown -R "$(id -un)" "$sdk" || die "the Android SDK in $sdk could not be handed to the row's user"
  fi
  if [ -d "$sdk" ]; then
    echo "macos-vm: guest setup: the image's Android SDK, in $sdk"
    add_line 'export ANDROID_HOME="$HOME/android-sdk"'
    add_line 'export ANDROID_SDK_ROOT="$ANDROID_HOME"'
    add_line 'export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"'
  else
    echo "macos-vm: guest setup: this image has no Android SDK, so ANDROID_HOME is not set"
  fi
fi

if [ -n "$(value_of chrome)" ]; then
  echo "macos-vm: guest setup: chrome"
  INPUTS_FLOOR="$(floor_of "$(value_of chrome)")" bash "$capabilities/chrome/install_chrome.sh"
fi

if [ -n "$(value_of firefox)" ]; then
  echo "macos-vm: guest setup: firefox"
  INPUTS_FLOOR="$(floor_of "$(value_of firefox)")" bash "$capabilities/firefox/install_firefox.sh"
  add_line 'export PATH="/opt/geckodriver-pinned:$PATH"'
fi

if [ -n "$(value_of safari)" ]; then
  echo "macos-vm: guest setup: safari"
  sudo safaridriver --enable
  safaridriver --version
  clang -O2 -Wall -Werror -o "$state/safari_launch" "$capabilities/safari/safari_launch.c"
  add_line "export SAFARI_EXECUTABLE=$(printf '%q' "$state/safari_launch")"
  add_line "export SAFARI_LAUNCH_LIMIT=$MACOS_VM_SAFARI_LISTEN_LIMIT"
  "${MACOS_VM_PLISTBUDDY:-/usr/libexec/PlistBuddy}" -c "Print :CFBundleShortVersionString" /Applications/Safari.app/Contents/Info.plist
fi

if [ -n "$(value_of fat-volume)" ]; then
  echo "macos-vm: guest setup: fat-volume"
  INPUTS_KIND="$(value_of fat-volume)" bash "$capabilities/fat-volume/make_volume.sh"
fi

podfile="$(find . -name Podfile -not -path '*/.symlinks/*' -not -path '*/build/*' | sed -n 1p)"
if [ -n "$podfile" ] || [ -n "$(value_of ios-simulator)" ]; then
  # Cirrus Labs' images have pod from Homebrew, which is not on the path of runner.
  if [ -x /opt/homebrew/bin/pod ]; then add_line 'export PATH="$PATH:/opt/homebrew/bin"'; fi
  add_line 'export LANG=en_US.UTF-8'
  if ! command -v pod > /dev/null 2>&1; then
    echo "macos-vm: guest setup: CocoaPods"
    bash "$here/guest_cocoapods.sh" "$state/cocoapods"
    add_line "export GEM_HOME=$(printf '%q' "$state/cocoapods/gems") GEM_PATH=$(printf '%q' "$state/cocoapods/gems")"
    add_line "export PATH=$(printf '%q' "$state/cocoapods/gems/bin:$state/cocoapods/bin"):\"\$PATH\""
  fi
fi

if [ -n "$(value_of ios-simulator)" ]; then
  echo "macos-vm: guest setup: ios-simulator"
  ls -d /Applications/Xcode*.app/Contents/Developer > /dev/null 2>&1 ||
    die "the row asks for ios-simulator, and this image has no Xcode, only the Command Line Tools; build the image with MACOS_VM_XCODE_DIR"
  simulator="$capabilities/ios-simulator"
  runtime="$(value_of ios-simulator-runtime)"
  INPUTS_RUNTIME="${runtime:-newest}" INPUTS_MODEL="$(value_of ios-simulator-model)" bash "$simulator/install_runtime.sh"
  add_line "export DEVELOPER_DIR=$(printf '%q' "$(result_of developer_dir)")"
  version="$(result_of version)"
  SIMULATOR_UDID="$(result_of udid)" bash "$simulator/name_device.sh"
  udid="$(result_of udid)"
  # A pulled system has no shared cache of the phone's system libraries, and without one the
  # phone's WebKit ends at its start, "Library not loaded". install_runtime.sh builds it
  # for a runtime it fetched, never for one of the image; a cache that is there costs
  # seconds. The list of devices is keyed by the runtime's own name.
  phone_runtime="$(bounded_out "$MACOS_VM_PHONE_CACHE_LIMIT" xcrun simctl list -j devices | python3 -c '
import json, sys
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if any(device["udid"] == sys.argv[1] for device in devices):
        print(runtime)' "$udid")" || phone_runtime=""
  [ -n "$phone_runtime" ] || die "the device $udid is in no runtime of simctl's list, so the shared cache of its libraries cannot be built"
  bounded "$MACOS_VM_PHONE_CACHE_LIMIT" xcrun simctl runtime dyld_shared_cache update "$phone_runtime" ||
    die "the shared cache of $phone_runtime was not built, and the phone's browser does not start without it"
  bash "$simulator/wait_simulator.sh" "$udid" "$version"
  IOS_SIMULATOR_UDID="$udid" bash "$simulator/prove_safari_page.sh"
  bash "$simulator/lost_page.sh" arm
fi

if [ -n "$(value_of registry-cache)" ]; then
  echo "macos-vm: guest setup: registry-cache"
  python3 --version || die "the row has registry-cache, and this machine's python3 does not run"
  bash "$capabilities/registry-cache/ensure_oras.sh"
  if [ "$(result_of available)" = true ]; then add_line 'export PATH="/opt/oras:$PATH"'; fi
fi

# What the scripts above handed on by write_result.
if [ -f "$RUNNER_TEMP/run-env.sh" ]; then
  printf '. %q\n' "$RUNNER_TEMP/run-env.sh" >> "$env_file"
fi
# The row's windows open from here on, so the screen is looked at once more for a setup
# assistant over them, of the row's own user alone. At a console with nobody logged in
# macOS runs one as its own set-up user, and loginwindow waits 60 seconds after that one
# loses it; then the ssh connections drop.
if pgrep -u "$(id -u)" -x "Setup Assistant" > /dev/null 2>&1; then
  sudo pkill -u "$(id -u)" -x "Setup Assistant" || true  # passes: it may have ended by itself
  echo "::warning::macos-vm: the setup assistant was over the desktop at the end of the row's setup, and was ended; screen_arm64.sh should have kept it from starting" >&2
fi
echo "macos-vm: guest setup done"
