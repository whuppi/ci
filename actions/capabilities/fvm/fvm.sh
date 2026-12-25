#!/usr/bin/env bash
# The fvm capability's logic, in the steps of action.yml, each one a phase:
#
#   version  names the Flutter version of .fvmrc in the working folder (the
#            SDK cache's key is that version, never a hash of the file: `fvm
#            install` rewrites .fvmrc). Result lines: version=<version> and
#            floor=<the package's floor version when FVM_FLOOR is true, else
#            empty> (see floor below)
#   tool     downloads the pinned, hash-verified FVM tool, unpacks it into
#            RUNNER_TOOL_CACHE/fvm and copies the whole tool into a fixed
#            folder: /c/fvm on Windows, /opt/fvm elsewhere. On Windows it also
#            creates RUNNER_TEMP/pub-cache.
#   sdk      puts that folder on this step's PATH, points FVM_CACHE_PATH at
#            ~/.fvm_cache (and PUB_CACHE at RUNNER_TEMP/pub-cache on Windows),
#            then runs `fvm install` and `fvm flutter pub get`, so every make
#            target runs against a fully resolved package.
#   floor    runs only when the row asks for it (FVM_FLOOR=true in the
#            version phase, an input of action.yml): reads
#            FLUTTER_FLOOR_VERSION from the package's tool/versions.env
#            (FVM_FLOOR_PINS names another file) through tool/pins.sh, and
#            runs `fvm install <version>` after the sdk phase. The floor SDK
#            is the folder versions/<version> of the SDK cache
#            ($HOME/.fvm_cache, as in the sdk phase); the phase runs its dart
#            --version and appends floor-dart=<path of its dart> and
#            floor-flutter=<path of its flutter> (dart.bat and flutter.bat on
#            Windows). A package runs the floor through these two programs.
#
# Between `tool` and `sdk` action.yml writes the fixed literals to GITHUB_PATH
# and GITHUB_ENV, per system: the script never writes either. It reads the
# pins from tool/versions.env and downloads through tool/fetch_verified.sh,
# both found from this file's own location.
#
# Result: when RESULT_FILE names a file, the lines of the phase are appended
# to it (action.yml names GITHUB_OUTPUT).
#
# Overrides for the offline test (fvm_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   FVM_ROOT       a prefix put before the two fixed folders (/c/fvm and
#                  /opt/fvm); default empty
#   FVM_AS_ROOT    the command that runs a write as root on Linux and macOS;
#                  set and empty runs it as the caller (default sudo)
#   FVM_FETCH      the download script (default tool/fetch_verified.sh)
#
# The platform comes from uname, which a test replaces by a stub on PATH.
#
# Usage: fvm.sh version | tool | sdk | floor
set -euo pipefail

phase="${1:?usage: fvm.sh version | tool | sdk | floor}"

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

# This action's files live in the whuppi/ci checkout, not the repository
# workspace.
CI_ROOT="$(ci_root)"

root="${FVM_ROOT:-}"
as_root="$(as_root FVM)"
fetch="${FVM_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"

sdk_version() {
  local v
  v=$(jq -r '.flutter // empty' .fvmrc)
  [ -n "$v" ] || { echo "::error::fvm: .fvmrc names no flutter version" >&2; exit 1; }
  write_result version "$v"
  # The floor's version joins the SDK cache's key, so a floor row and a plain
  # row do not share one entry; a row that asks for it is refused here, before
  # any download, when the package pins none.
  local floor=""
  if [ "${FVM_FLOOR:-false}" = true ]; then
    floor="$(floor_pin)"
  fi
  write_result floor "$floor"
}

# ── Detect OS + arch ───────────────────────────────────────────────────
detect() {
  case "$(uname -s)" in
    Linux*)  OS=linux ;;
    Darwin*) OS=macos ;;
    MINGW*|MSYS*|CYGWIN*) OS=windows ;;
    *)       echo "::error::fvm: Unsupported OS: $(uname -s)" >&2; exit 1 ;;
  esac

  case "$(uname -m)" in
    x86_64)  ARCH=x64 ;;
    arm64|aarch64) ARCH=arm64 ;;
    *)       echo "::error::fvm: Unsupported arch: $(uname -m)" >&2; exit 1 ;;
  esac
}

# The folder that holds the whole tool on every run, a fixed literal.
dest_dir() {
  case "$OS" in
    windows) DEST="$root/c/fvm" ;;
    *)       DEST="$root/opt/fvm" ;;
  esac
}

install_tool() {
  # Pinned version + per-platform sha256, single source of truth.
  source "$CI_ROOT/tool/versions.env"

  detect
  echo "Platform: $OS-$ARCH — fvm $FVM_VERSION"

  # ── Download + verify + extract ────────────────────────────────────
  # sha256 is pinned per platform; fetch_verified refuses on mismatch
  # or a missing pin, so a repointed tag can't swap the tool out.
  INSTALL_DIR="$RUNNER_TOOL_CACHE/fvm"
  mkdir -p "$INSTALL_DIR"

  # Uppercase via tr, not bash case-modification expansion: macOS ships
  # bash 3.2, which lacks it and errors "bad substitution".
  os_up=$(printf '%s' "$OS" | tr '[:lower:]' '[:upper:]')
  arch_up=$(printf '%s' "$ARCH" | tr '[:lower:]' '[:upper:]')
  HASH_VAR="FVM_SHA256_${os_up}_${arch_up}"
  EXPECTED="${!HASH_VAR:-}"
  base="https://github.com/leoafarias/fvm/releases/download/$FVM_VERSION"

  if [[ "$OS" == "windows" ]]; then
    bash "$fetch" \
      "$base/fvm-$FVM_VERSION-$OS-$ARCH.zip" "$EXPECTED" "$RUNNER_TEMP/fvm.zip"
    bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$RUNNER_TEMP/fvm.zip" "$INSTALL_DIR"
    rm -f "$RUNNER_TEMP/fvm.zip"
  else
    bash "$fetch" \
      "$base/fvm-$FVM_VERSION-$OS-$ARCH.tar.gz" "$EXPECTED" "$RUNNER_TEMP/fvm.tar.gz"
    tar xzf "$RUNNER_TEMP/fvm.tar.gz" -C "$INSTALL_DIR"
    rm -f "$RUNNER_TEMP/fvm.tar.gz"
  fi

  # The archive extracts an fvm/ subdir: the launcher plus its bundled
  # src/ runtime.
  FVM_BIN="$INSTALL_DIR/fvm"
  ls -la "$FVM_BIN"/ | sed -n '1,5p'

  # Copy the WHOLE tool into a fixed literal dir that action.yml puts on PATH —
  # never the runner-derived toolcache dir, which the env-file audit
  # flags as a newline-injection surface. The launcher execs its bundled
  # src/ runtime, so copying the launcher alone would leave a dead script.
  # On Windows, fvm 4.x ships a native fvm.exe (plus its src/ runtime), not a
  # .bat: Git Bash's execvp auto-appends .exe, so a bare `fvm` on PATH
  # resolves straight to fvm.exe, exactly like the launcher elsewhere.
  dest_dir
  case "$OS" in
    windows)
      mkdir -p "$DEST"
      cp -R "$FVM_BIN/." "$DEST/"
      ;;
    *)
      $as_root mkdir -p "$DEST"
      $as_root cp -R "$FVM_BIN/." "$DEST/"
      ;;
  esac

  # On GitHub's Windows runners the checkout is on D: but pub's default
  # cache is on C:. Kotlin's incremental compiler runs File.relativeTo
  # across the two drive roots and throws "this and base files have
  # different roots" for any plugin carrying Kotlin sources (file_picker,
  # etc.) — flutter/flutter#105395, #88234, #136160. action.yml pins the cache
  # to the workspace drive so plugin sources and build output share one root;
  # the folder is made here.
  if [[ "$OS" == "windows" ]]; then
    mkdir -p "$RUNNER_TEMP/pub-cache"
  fi
}

install_sdk() {
  detect
  dest_dir

  # GITHUB_PATH reaches only later steps, so set PATH here too.
  export PATH="$DEST:$PATH"

  # Point fvm at its SDK cache, as action.yml does for every later step.
  FVM_CACHE="$HOME/.fvm_cache"
  export FVM_CACHE_PATH="$FVM_CACHE"

  if [[ "$OS" == "windows" ]]; then
    export PUB_CACHE="$RUNNER_TEMP/pub-cache"
  fi

  # ── Verify + install via bare `fvm` (uniform across every OS) ──
  fvm --version
  printf 'yes\nyes\n' | fvm install
  fvm flutter config --no-analytics 2>/dev/null || true

  echo "::group::SDK versions"
  fvm dart --version
  fvm flutter --version
  echo "::endgroup::"

  # Resolve the project's deps so every make target runs against a fully
  # resolved package. Without this a cold `dart analyze` (no .dart_tool,
  # empty pub cache) can't resolve dependency types, so `strict-inference`
  # flags every generic call as "can't infer" — a spurious flood that
  # vanishes once deps are present. `flutter pub get` is universal: it
  # works for pure-Dart packages too, and does not run native-asset build
  # hooks (those fire on run/build/test, not resolve).
  echo "::group::flutter pub get"
  fvm flutter pub get
  echo "::endgroup::"
}

# The floor SDK: the Flutter version the package pins as FLUTTER_FLOOR_VERSION
# in its own tool/versions.env, installed beside the one of .fvmrc. A package
# runs it through the two programs the phase names in its result.
install_floor() {
  detect
  dest_dir
  export PATH="$DEST:$PATH"
  export FVM_CACHE_PATH="$HOME/.fvm_cache"

  floor_version="$(floor_pin)"
  echo "::group::floor SDK $floor_version"
  printf 'yes\nyes\n' | fvm install "$floor_version"

  # The SDK is reached by its folder in fvm's cache, never through fvm: a
  # package's Makefile runs it as $(FVM_FLOOR_DART) and $(FVM_FLOOR_FLUTTER).
  local sdk="$FVM_CACHE_PATH/versions/$floor_version" ext=""
  [[ "$OS" == "windows" ]] && ext=".bat"
  local floor_dart="$sdk/bin/dart$ext" floor_flutter="$sdk/bin/flutter$ext"
  local program
  for program in "$floor_dart" "$floor_flutter"; do
    if [ ! -f "$program" ] || { [[ "$OS" != "windows" ]] && [ ! -x "$program" ]; }; then
      echo "::error::fvm: the floor SDK $floor_version has no runnable $program" >&2
      exit 1
    fi
  done
  "$floor_dart" --version
  echo "::endgroup::"

  write_result floor-dart "$floor_dart"
  write_result floor-flutter "$floor_flutter"
}

# The pinned floor version of the package's pin file, refused before any
# download when it is missing or is not digits and dots. The environment wins
# over the file, as everywhere (tool/pins.sh).
floor_pin() {
  local pins="${FVM_FLOOR_PINS:-$PWD/tool/versions.env}"
  source "$CI_ROOT/tool/pins.sh"
  load_pins "$pins" || exit 1
  local v="${FLUTTER_FLOOR_VERSION:-}"
  if [ -z "$v" ]; then
    echo "::error::fvm: the row asks for the floor SDK, tool/versions.env pins no FLUTTER_FLOOR_VERSION" >&2
    exit 1
  fi
  if ! [[ "$v" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    echo "::error::fvm: the row asks for the floor SDK, tool/versions.env pins FLUTTER_FLOOR_VERSION=$v, which is not a version" >&2
    exit 1
  fi
  printf '%s\n' "$v"
}

case "$phase" in
  version) sdk_version ;;
  tool)    install_tool ;;
  sdk)     install_sdk ;;
  floor)   install_floor ;;
  *)       echo "usage: fvm.sh version | tool | sdk | floor" >&2; exit 2 ;;
esac
