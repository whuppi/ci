#!/usr/bin/env bash
# Proves emulator_version.sh offline in a fake SDK: nothing is installed when the
# emulator and the image are there; a stub sdkmanager installs them when they
# are not; the emulator's version comes from its manifest, else from running it;
# and each way the key could go unversioned stops the script with an error.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

# sdk <name> [flags]: builds a fake SDK at $dir/<name>. Flags: nomgr (no sdkmanager),
# noemu (no emulator program), noimg (no system image), nomanifest (no emulator
# manifest), nopkgrev (a manifest that holds no revision line).
sdk() {
  local s="$dir/$1" f
  shift
  mkdir -p "$s/emulator" "$s/system-images/android-30/aosp_atd/x86_64" "$s/cmdline-tools/latest/bin"
  for f in "$@"; do eval "flag_$f=1"; done
  if [ -z "${flag_nomgr:-}" ]; then
    cat > "$s/cmdline-tools/latest/bin/sdkmanager" <<'STUB'
#!/usr/bin/env bash
echo "sdkmanager $*" >> "$LOG"
[ "$1" != --licenses ] || exit 0
mkdir -p "$ANDROID_HOME/emulator" "$ANDROID_HOME/system-images/android-30/aosp_atd/x86_64"
printf 'Pkg.Revision=36.1.9\n' > "$ANDROID_HOME/emulator/source.properties"
printf 'Pkg.Revision=12\n' > "$ANDROID_HOME/system-images/android-30/aosp_atd/x86_64/source.properties"
printf '#!/usr/bin/env bash\n' > "$ANDROID_HOME/emulator/emulator"
STUB
    chmod +x "$s/cmdline-tools/latest/bin/sdkmanager"
    # A name that must not be picked: the launcher is found by its bin/ path.
    mkdir -p "$s/cmdline-tools/latest/lib"
    echo "not a program" > "$s/cmdline-tools/latest/lib/sdkmanager-classpath.jar"
  fi
  if [ -z "${flag_noemu:-}" ]; then printf '#!/usr/bin/env bash\necho "Android emulator version 35.4.2.0 (build_id 1)"\n' > "$s/emulator/emulator"; chmod +x "$s/emulator/emulator"; fi
  [ -n "${flag_noimg:-}" ] || printf 'Pkg.Revision=12\n' > "$s/system-images/android-30/aosp_atd/x86_64/source.properties"
  if [ -z "${flag_nomanifest:-}" ]; then
    if [ -n "${flag_nopkgrev:-}" ]; then echo "Pkg.Desc=Emulator" > "$s/emulator/source.properties"; else printf 'Pkg.Desc=Emulator\nPkg.Revision=36.1.9\n' > "$s/emulator/source.properties"; fi
  fi
  unset flag_nomgr flag_noemu flag_noimg flag_nomanifest flag_nopkgrev
}

run() { # run <expected exit> <sdk name>: result in $dir/result, output in $dir/out, calls in $dir/log
  local want="$1" got=0
  : > "$dir/result"; : > "$dir/log"
  env ANDROID_HOME="$dir/$2" INPUTS_API_LEVEL="${api:-30}" RESULT_FILE="$dir/result" LOG="$dir/log" bash "$here/emulator_version.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "$2: exit $got, expected $want"; }
}

# Everything present: nothing is installed.
sdk full
run 0 full
[ ! -s "$dir/log" ] || fail "sdkmanager was called although everything is installed"
printf 'version=36.1.9\nimage=12\n' > "$dir/want"
cmp -s "$dir/result" "$dir/want" || { cat "$dir/result" >&2; fail "result lines differ"; }
has "$dir/out" "Emulator version: 36.1.9; system image android-30 aosp_atd revision 12"
ok "an installed emulator and image: the manifest's version and the image revision, no install"

# Nothing present: the licences, then the install, then the read.
sdk empty noemu noimg nomanifest
rm -f "$dir/empty/emulator/emulator"
run 0 empty
has "$dir/log" "sdkmanager --licenses"
has "$dir/log" "sdkmanager emulator platform-tools system-images;android-30;aosp_atd;x86_64"
hasnt_jar=$(grep -c "classpath" "$dir/log" || true)
[ "$hasnt_jar" = 0 ] || fail "the jar was run as the launcher"
cmp -s "$dir/result" "$dir/want" || { cat "$dir/result" >&2; fail "result lines differ after an install"; }
ok "a missing emulator and image are installed through the bin/ launcher, licences first"

# A missing image alone installs too.
sdk noimage noimg
run 0 noimage
has "$dir/log" "sdkmanager emulator platform-tools system-images;android-30;aosp_atd;x86_64"
ok "a missing system image alone triggers the install"

# No launcher to install with.
sdk nomgr-sdk nomgr noimg
run 1 nomgr-sdk
has "$dir/out" "::error::android-emulator: sdkmanager launcher not found under $dir/nomgr-sdk/cmdline-tools"
ok "no sdkmanager launcher: an error that names the folder"

# No manifest: the version comes from running the emulator.
sdk run-version nomanifest
run 0 run-version
printf 'version=35.4.2\nimage=12\n' > "$dir/want2"
cmp -s "$dir/result" "$dir/want2" || { cat "$dir/result" >&2; fail "version from -version differs"; }
ok "without a manifest the version is read from emulator -version"

# A manifest without a revision line falls back the same way.
sdk norev nopkgrev
run 0 norev
cmp -s "$dir/result" "$dir/want2" || { cat "$dir/result" >&2; fail "version from -version differs (no revision line)"; }
ok "a manifest with no revision line falls back to emulator -version"

# Nothing parseable: its output is shown, then the error.
sdk noparse nomanifest
printf '#!/usr/bin/env bash\necho "needs a display"\n' > "$dir/noparse/emulator/emulator"
run 1 noparse
has "$dir/out" "--- emulator -version output ---"
has "$dir/out" "needs a display"
has "$dir/out" "::error::android-emulator: Android emulator version could not be read from $dir/noparse/emulator/emulator — the AVD cache key would be unversioned"
[ ! -s "$dir/result" ] || fail "a result was written without a version"
ok "an unreadable version shows the emulator's output and fails, writing nothing"

# An image whose manifest has no revision.
sdk norevimg
echo "Pkg.Desc=Image" > "$dir/norevimg/system-images/android-30/aosp_atd/x86_64/source.properties"
run 1 norevimg
has "$dir/out" "::error::android-emulator: system image revision could not be read from $dir/norevimg/system-images/android-30/aosp_atd/x86_64/source.properties — the AVD cache key would be unversioned"
[ ! -s "$dir/result" ] || fail "a result was written without an image revision"
ok "an unreadable image revision fails, writing nothing"

# API 24 has no ATD image: the default image's package, folder and manifest.
mkdir -p "$dir/api24/emulator" "$dir/api24/system-images/android-24/default/x86_64" "$dir/api24/cmdline-tools/latest/bin"
printf 'Pkg.Revision=36.1.9\n' > "$dir/api24/emulator/source.properties"
printf 'Pkg.Revision=7\n' > "$dir/api24/system-images/android-24/default/x86_64/source.properties"
printf '#!/usr/bin/env bash\n' > "$dir/api24/emulator/emulator"
cat > "$dir/api24/cmdline-tools/latest/bin/sdkmanager" <<'STUB'
#!/usr/bin/env bash
echo "sdkmanager $*" >> "$LOG"
STUB
chmod +x "$dir/api24/cmdline-tools/latest/bin/sdkmanager"
api=24 run 0 api24
printf 'version=36.1.9\nimage=7\n' > "$dir/want"
cmp -s "$dir/result" "$dir/want" || { cat "$dir/result" >&2; fail "API 24: result lines differ"; }
has "$dir/out" "Emulator version: 36.1.9; system image android-24 default revision 7"
[ ! -s "$dir/log" ] || fail "API 24: sdkmanager was called although the default image is installed"
rm "$dir/api24/system-images/android-24/default/x86_64/source.properties"
api=24 run 1 api24
has "$dir/log" "sdkmanager emulator platform-tools system-images;android-24;default;x86_64"
ok "API 24: the default image's manifest is read, and its package is the one installed when missing"

# A level with no image fails before anything is installed.
api=20 run 1 full
has "$dir/out" "::error::android-emulator: no x86_64 system image for API level 20"
[ ! -s "$dir/log" ] || fail "API 20: sdkmanager was called"
ok "a level with no image of any tag fails before the install"

echo "emulator_version_test: all cases pass"
