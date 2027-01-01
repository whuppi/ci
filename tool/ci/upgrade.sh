#!/usr/bin/env bash
# The upgrade job — the ONE place that watches every pinned tool/binary version
# whuppi/ci owns and can bump automatically. self-upgrade.yml runs `apply`
# daily and opens a single reviewed PR with whatever drifted; a whuppi/ci
# release then carries the bump to every repository.
#
# Watched here (clean upstream, real churn — all in tool/versions.env):
#   fvm tool      FVM_VERSION + 5 sha256         leoafarias/fvm
#   Chrome        CHROME_VERSION + 6 sha256      chrome-for-testing (Stable)
#   Firefox       FIREFOX_VERSION + 3 sha256     product-details.mozilla.org + archive.mozilla.org
#   Firefox for Android  FIREFOX_ANDROID_VERSION + 2 sha256  archive.mozilla.org (fenix)
#   geckodriver   GECKODRIVER_VERSION + 3 sha256 mozilla/geckodriver
#   cloudflared   CLOUDFLARED_VERSION + 5 sha256 cloudflare/cloudflared
#   zizmor gate   ZIZMOR_VERSION                 PyPI (ZIZMOR_HOLD_BELOW caps it)
#   actionlint    ACTIONLINT_VERSION             rhysd/actionlint
#   pinact        PINACT_VERSION                 suzuki-shunsuke/pinact
#   Dart SDK      DART_SDK_VERSION + 1 sha256    dart-archive stable channel
#   rustup-init   RUSTUP_INIT_VERSION + 1 sha256 rust-lang release archive
#   Android Command-line Tools  ANDROID_CMDLINE_TOOLS_VERSION  Google's SDK repository index
#   Rust toolchain RUST_VERSION                       rust-lang stable channel
#
# Owned elsewhere by design (NOT here):
#   GitHub-action SHAs             Dependabot (.github/dependabot.yml, this repo)
#   Flutter SDK (.fvmrc), lockfiles  repositories, via reusable upgrade-check.yml
#
# JSON is parsed with jq — gh's embedded `--jq` for gh-api responses,
# ensure_jq + jq for curl'd manifests. In-place version bumps stay targeted
# sed (to preserve each file's formatting). No python, no dart.
#
# Usage:  tool/ci/upgrade.sh check              # report drift, write nothing
#         tool/ci/upgrade.sh apply              # rewrite the pinned files in place
#         tool/ci/upgrade.sh verify-pinned      # re-hash the pins, flag a repoint
#         tool/ci/upgrade.sh check-availability # HEAD the pins, flag a prune
#         tool/ci/upgrade.sh check-ios-runtimes # an iOS in Apple's index that the
#                                               # ios-simulator table lacks (reads only)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"  # tool/ci/ → repo root
VERSIONS="$ROOT/tool/versions.env"

# shellcheck source=/dev/null  # runtime path; not followed at lint time
source "$VERSIONS"
source "$ROOT/tool/ci/lib.sh"
source "$ROOT/tool/ci/upgrade_lib.sh"

MODE="${1:-check}"
case "$MODE" in
  check|apply|verify-pinned|check-availability|check-ios-runtimes) ;;
  *) echo "usage: tool/ci/upgrade.sh [check|apply|verify-pinned|check-availability|check-ios-runtimes]" >&2; exit 2 ;;
esac

ensure_jq

DART_ARCHIVE="https://storage.googleapis.com/dart-archive/channels/stable/release"
FIREFOX_ARCHIVE="https://archive.mozilla.org/pub/firefox/releases"
FENIX_ARCHIVE="https://archive.mozilla.org/pub/fenix/releases"
RUSTUP_ARCHIVE="https://static.rust-lang.org/rustup/archive"

drift=0
blocked=0   # a bump whose asset fetch failed sets this; the run then exits
            # nonzero at the end instead of passing silently.

# sha256 of a downloadable asset, or empty on failure. Downloads to a file
# (never a shell var) so binary content survives intact and a 404 can't
# masquerade as the empty-string hash.
sha256_of() {  # url
  local tmp; tmp="$(mktemp)"
  if _fetch "$1" -o "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
    sha256_file "$tmp"
  fi
  rm -f "$tmp"
}

# Every pinned asset as tool<TAB>platform<TAB>url<TAB>sha256. Single source for
# the checks below; mirrors the bump blocks, so keep the two in sync.
asset_urls() {
  local fu="https://github.com/leoafarias/fvm/releases/download/$FVM_VERSION"
  printf 'fvm\tlinux-x64\t%s\t%s\n'   "$fu/fvm-$FVM_VERSION-linux-x64.tar.gz"   "$FVM_SHA256_LINUX_X64"
  printf 'fvm\tlinux-arm64\t%s\t%s\n' "$fu/fvm-$FVM_VERSION-linux-arm64.tar.gz" "$FVM_SHA256_LINUX_ARM64"
  printf 'fvm\tmacos-arm64\t%s\t%s\n' "$fu/fvm-$FVM_VERSION-macos-arm64.tar.gz" "$FVM_SHA256_MACOS_ARM64"
  printf 'fvm\tmacos-x64\t%s\t%s\n'   "$fu/fvm-$FVM_VERSION-macos-x64.tar.gz"   "$FVM_SHA256_MACOS_X64"
  printf 'fvm\twindows-x64\t%s\t%s\n' "$fu/fvm-$FVM_VERSION-windows-x64.zip"    "$FVM_SHA256_WINDOWS_X64"
  local cf="https://github.com/cloudflare/cloudflared/releases/download/$CLOUDFLARED_VERSION"
  printf 'cloudflared\tlinux-x64\t%s\t%s\n'   "$cf/cloudflared-linux-amd64"       "$CLOUDFLARED_SHA256_LINUX_X64"
  printf 'cloudflared\tlinux-arm64\t%s\t%s\n' "$cf/cloudflared-linux-arm64"       "$CLOUDFLARED_SHA256_LINUX_ARM64"
  printf 'cloudflared\tmacos-arm64\t%s\t%s\n' "$cf/cloudflared-darwin-arm64.tgz"  "$CLOUDFLARED_SHA256_MACOS_ARM64"
  printf 'cloudflared\tmacos-x64\t%s\t%s\n'   "$cf/cloudflared-darwin-amd64.tgz"  "$CLOUDFLARED_SHA256_MACOS_X64"
  printf 'cloudflared\twindows-x64\t%s\t%s\n' "$cf/cloudflared-windows-amd64.exe" "$CLOUDFLARED_SHA256_WINDOWS_X64"
  local cu="https://storage.googleapis.com/chrome-for-testing-public/$CHROME_VERSION"
  ou="https://github.com/oras-project/oras/releases/download/v$ORAS_VERSION"
  printf 'oras\tlinux-x64\t%s\t%s\n'   "$ou/oras_${ORAS_VERSION}_linux_amd64.tar.gz"  "$ORAS_SHA256_LINUX_X64"
  printf 'oras\tlinux-arm64\t%s\t%s\n' "$ou/oras_${ORAS_VERSION}_linux_arm64.tar.gz"  "$ORAS_SHA256_LINUX_ARM64"
  printf 'oras\tmacos-arm64\t%s\t%s\n' "$ou/oras_${ORAS_VERSION}_darwin_arm64.tar.gz" "$ORAS_SHA256_MACOS_ARM64"
  printf 'oras\tmacos-x64\t%s\t%s\n'   "$ou/oras_${ORAS_VERSION}_darwin_amd64.tar.gz" "$ORAS_SHA256_MACOS_X64"
  printf 'oras\twindows-x64\t%s\t%s\n' "$ou/oras_${ORAS_VERSION}_windows_amd64.zip"   "$ORAS_SHA256_WINDOWS_X64"
  printf 'oras\twindows-arm64\t%s\t%s\n' "$ou/oras_${ORAS_VERSION}_windows_arm64.zip" "$ORAS_SHA256_WINDOWS_ARM64"
  printf 'dart-sdk\tlinux-x64\t%s\t%s\n' "$DART_ARCHIVE/$DART_SDK_VERSION/sdk/dartsdk-linux-x64-release.zip" "$DART_SDK_SHA256_LINUX_X64"
  printf 'chrome\tlinux-x64\t%s\t%s\n'   "$cu/linux64/chrome-linux64.zip"     "$CHROME_SHA256_LINUX_X64"
  printf 'chrome\tmacos-arm64\t%s\t%s\n' "$cu/mac-arm64/chrome-mac-arm64.zip" "$CHROME_SHA256_MACOS_ARM64"
  printf 'chrome\tmacos-x64\t%s\t%s\n'   "$cu/mac-x64/chrome-mac-x64.zip"     "$CHROME_SHA256_MACOS_X64"
  printf 'chrome\twindows-x64\t%s\t%s\n' "$cu/win64/chrome-win64.zip"         "$CHROME_SHA256_WINDOWS_X64"
  printf 'chromedriver\tlinux-x64\t%s\t%s\n'   "$cu/linux64/chromedriver-linux64.zip"     "$CHROMEDRIVER_SHA256_LINUX_X64"
  printf 'chromedriver\tmacos-arm64\t%s\t%s\n' "$cu/mac-arm64/chromedriver-mac-arm64.zip" "$CHROMEDRIVER_SHA256_MACOS_ARM64"
  printf 'chromedriver\tmacos-x64\t%s\t%s\n'   "$cu/mac-x64/chromedriver-mac-x64.zip"     "$CHROMEDRIVER_SHA256_MACOS_X64"
  printf 'chromedriver\twindows-x64\t%s\t%s\n' "$cu/win64/chromedriver-win64.zip"         "$CHROMEDRIVER_SHA256_WINDOWS_X64"
  local fx="$FIREFOX_ARCHIVE/$FIREFOX_VERSION"
  printf 'firefox\tlinux-x64\t%s\t%s\n'   "$fx/linux-x86_64/en-US/firefox-$FIREFOX_VERSION.tar.xz" "$FIREFOX_SHA256_LINUX_X64"
  printf 'firefox\tmacos\t%s\t%s\n'       "$fx/mac/en-US/Firefox%20$FIREFOX_VERSION.dmg"           "$FIREFOX_SHA256_MACOS"
  printf 'firefox\twindows-x64\t%s\t%s\n' "$fx/win64/en-US/Firefox%20Setup%20$FIREFOX_VERSION.exe" "$FIREFOX_SHA256_WINDOWS_X64"
  local fa="$FENIX_ARCHIVE/$FIREFOX_ANDROID_VERSION/android"
  printf 'firefox-android\tx86_64\t%s\t%s\n'    "$fa/fenix-$FIREFOX_ANDROID_VERSION-android-x86_64/fenix-$FIREFOX_ANDROID_VERSION.multi.android-x86_64.apk"       "$FIREFOX_ANDROID_SHA256_X86_64"
  printf 'firefox-android\tarm64-v8a\t%s\t%s\n' "$fa/fenix-$FIREFOX_ANDROID_VERSION-android-arm64-v8a/fenix-$FIREFOX_ANDROID_VERSION.multi.android-arm64-v8a.apk" "$FIREFOX_ANDROID_SHA256_ARM64_V8A"
  local gu="https://github.com/mozilla/geckodriver/releases/download/v$GECKODRIVER_VERSION"
  printf 'geckodriver\tlinux-x64\t%s\t%s\n'   "$gu/geckodriver-v$GECKODRIVER_VERSION-linux64.tar.gz"       "$GECKODRIVER_SHA256_LINUX_X64"
  printf 'geckodriver\tmacos-arm64\t%s\t%s\n' "$gu/geckodriver-v$GECKODRIVER_VERSION-macos-aarch64.tar.gz" "$GECKODRIVER_SHA256_MACOS_ARM64"
  printf 'geckodriver\twindows-x64\t%s\t%s\n' "$gu/geckodriver-v$GECKODRIVER_VERSION-win64.zip"             "$GECKODRIVER_SHA256_WINDOWS_X64"
  local ru="$RUSTUP_ARCHIVE/$RUSTUP_INIT_VERSION/x86_64-unknown-linux-gnu/rustup-init"
  printf 'rustup-init\tlinux-x64\t%s\t%s\n' "$ru" "$RUSTUP_INIT_SHA256_LINUX_X64"
}

# Pinned assets too large to download each day, same line format. Only
# check_availability reads this list (a HEAD request); verify_pinned does not.
# The Ubuntu image is about 600 MB and each iOS 15 simulator runtime 5.4 GB,
# so the daily job never downloads them. Every boot of capabilities/linux-vm
# and every install of capabilities/ios-simulator verifies its sha256 through
# fetch_verified.sh. The iOS lines are the `package` lines of the capability's
# runtimes.txt (a package whose sha256 is not pinned yet has an empty one).
# Nothing here is bumped: Ubuntu 20.04 is out of standard support and Apple
# publishes no newer iOS 15 simulator, so a move to another image or runtime is
# a decision made by hand.
IOS_RUNTIMES_TABLE="$ROOT/actions/capabilities/ios-simulator/runtimes.txt"
large_asset_urls() {
  local version how url_var sha_var
  printf 'ubuntu-image\tlinux-vm\t%s\t%s\n' "$LINUX_VM_UBUNTU_2004_URL" "$LINUX_VM_UBUNTU_2004_SHA256"
  printf 'x86sim\tlinux-x64\t%s\t%s\n' "https://github.com/x86sim/x86sim/releases/download/v$X86SIM_VERSION/x86sim-$X86SIM_VERSION-x86_64.AppImage" "$X86SIM_SHA256_LINUX_X64"
  # The build of the arm64 machine's emulator takes the notices of upstream's release.
  printf 'reims-vgpu\tlinux-x64\t%s\t%s\n' "https://github.com/steelbrain/reims-vgpu/releases/download/$REIMS_VGPU_RELEASE/reims-vgpu-${REIMS_VGPU_RELEASE#nightly-}-linux-x86_64.tar.gz" "$REIMS_VGPU_RELEASE_SHA256_LINUX_X64"
  while IFS=$'\t' read -r version how _; do
    [ "$how" = package ] || continue
    url_var="IOS_RUNTIME_${version//./_}_URL"
    sha_var="IOS_RUNTIME_${version//./_}_SHA256"
    printf 'ios-runtime\tios-simulator-%s\t%s\t%s\n' "$version" "${!url_var:-}" "${!sha_var:-}"
  done < <(awk '$0 !~ /^#/ && NF' "$IOS_RUNTIMES_TABLE")
}

# Apple's index of simulator downloads, as a plist.
IOS_RUNTIME_INDEX_URL="${IOS_RUNTIME_INDEX_URL:-https://devimages-cdn.apple.com/downloads/xcode/simulators/index2.dvtdownloadableindex}"

# Released iOS versions in the index file $1, one per line: every entry named
# "iOS ..." that is not a beta or a release candidate, by the version of its
# simulatorVersion. The plist is XML with one tag to a line.
ios_index_versions() {  # index file -> versions
  awk '
    /<key>name<\/key>/ { getline; name = $0; sub(/.*<string>/, "", name); sub(/<\/string>.*/, "", name); in_sim = 0; next }
    /<key>simulatorVersion<\/key>/ { in_sim = 1; next }
    in_sim && /<key>version<\/key>/ {
      getline; v = $0; sub(/.*<string>/, "", v); sub(/<\/string>.*/, "", v); in_sim = 0
      if (name ~ /^iOS / && name !~ /beta/ && name !~ /Release Candidate/) print v
    }' "$1" | sort -u
}

# Reports, never writes, a released iOS version of Apple's index that runtimes.txt
# lacks, as `ios-runtime <version> is in Apple's index and not in runtimes.txt`,
# and fails on one: a new iOS becomes a visible finding, then a pull request that
# adds the line. Majors before 15, the majors the table's `# excluded major:`
# lines name (no hosted Xcode runs them) and the versions its
# `# excluded version:` lines name (no hosted Mac runs them) are skipped. The
# other way round too: a line of runtimes.txt whose version the index no longer
# holds is reported as `ios-runtime <version> is in runtimes.txt and no longer
# in Apple's index`, since the capability can no longer fetch it. An index that
# cannot be fetched, or holds no version, is an error: the check then has nothing
# to judge.
check_ios_runtimes() {
  local index found=0 bad=0 version major listed
  index="$(mktemp)"
  # The size too: a curl of macOS ends 0 on a file:// fetch that failed with --retry.
  if ! _fetch "$IOS_RUNTIME_INDEX_URL" -o "$index" 2>/dev/null || [ ! -s "$index" ]; then
    rm -f "$index"
    echo "::error::ios-runtime: Apple's index could not be fetched: $IOS_RUNTIME_INDEX_URL" >&2
    return 1
  fi
  while IFS= read -r version; do
    found=1
    major="${version%%.*}"
    [ "$major" -ge 15 ] 2>/dev/null || continue
    if grep -E "^# excluded major: $major\$" "$IOS_RUNTIMES_TABLE" > /dev/null; then continue; fi
    if grep -F -x "# excluded version: $version" "$IOS_RUNTIMES_TABLE" > /dev/null; then continue; fi

    if ! awk -F'\t' -v v="$version" '$0 !~ /^#/ && ($1 "") == v { f = 1 } END { exit !f }' "$IOS_RUNTIMES_TABLE"; then
      echo "::error::ios-runtime $version is in Apple's index and not in runtimes.txt" >&2
      bad=1
    fi
  done < <(ios_index_versions "$index")
  listed="$(ios_index_versions "$index")"
  rm -f "$index"
  if [ "$found" -eq 0 ]; then
    echo "::error::ios-runtime: no iOS version could be read from Apple's index: $IOS_RUNTIME_INDEX_URL" >&2
    return 1
  fi
  while IFS= read -r version; do
    if ! grep -F -x -- "$version" <<< "$listed" > /dev/null; then
      echo "::error::ios-runtime $version is in runtimes.txt and no longer in Apple's index" >&2
      bad=1
    fi
  done < <(awk -F'\t' '$0 !~ /^#/ && NF >= 3 { print $1 }' "$IOS_RUNTIMES_TABLE")
  [ "$bad" -eq 0 ] && echo "check-ios-runtimes: runtimes.txt and the released iOS versions of Apple's index are the same."
  return "$bad"
}

# HTTP status of a URL, following GitHub's asset redirect, or 000 if unreachable.
# Always exits 0 so a caller's $(...) never trips set -e.
http_status() {  # url -> code
  local code
  code="$(curl -sS -o /dev/null -IL --connect-timeout 10 --retry 2 --retry-delay 2 --max-time 30 \
          --max-redirs 5 -w '%{http_code}' "$1" 2>/dev/null || true)"
  printf '%s' "${code:-000}"
}

# Daily integrity: a 404/410 means the pin was pruned, a 200 with a changed hash
# means a same-version repoint. A transient code warns rather than failing.
verify_pinned() {
  local t=0 tool plat url want code got
  while IFS=$'\t' read -r tool plat url want; do
    code="$(http_status "$url")"
    case "$code" in
      404|410) echo "::error::verify-pinned: $tool $plat pruned upstream ($code), re-pin: $url" >&2; t=1; continue ;;
      200) ;;
      *) echo "::warning::verify-pinned: $tool $plat HEAD returned $code (transient?): $url" >&2; continue ;;
    esac
    got="$(sha256_of "$url")"
    if [ -z "$got" ]; then
      echo "::warning::verify-pinned: $tool $plat 200 but empty body (transient?): $url" >&2
    elif [ "$got" != "$want" ]; then
      echo "::error::verify-pinned: $tool $plat REPOINT, pinned $want now $got: $url" >&2; t=1
    fi
  done < <(asset_urls)
  [ "$t" -eq 0 ] && { echo "verify-pinned: all pinned assets present and matching."; return 0; }  # passes: every pinned asset was read and matched
  echo "::error::verify-pinned: a pinned asset is gone or changed; do NOT bump, investigate" >&2
  return 1
}

# PR hot-path existence check, HEAD only (no download or hash). Fails on a
# definitive 404/410, warns on transient. Runs on PR activity, so a disabled
# daily cron can't hide a pruned pin until the build breaks.
check_availability() {
  local bad=0 tool plat url _sha code
  while IFS=$'\t' read -r tool plat url _sha; do
    code="$(http_status "$url")"
    case "$code" in
      200) ;;
      404|410) echo "::error::pin unavailable: $tool $plat gone upstream ($code): $url" >&2; bad=1 ;;
      *) echo "::warning::pin check: $tool $plat HEAD returned $code (transient?): $url" >&2 ;;
    esac
  done < <(asset_urls; large_asset_urls)
  [ "$bad" -eq 0 ] && echo "check-availability: all pinned assets reachable."
  return "$bad"
}

# Each check runs alone, then exits.
if [ "$MODE" = verify-pinned ]; then verify_pinned && exit 0; exit 1; fi  # passes: the check's verdict is the exit code
if [ "$MODE" = check-availability ]; then check_availability && exit 0; exit 1; fi  # passes: the check's verdict is the exit code
if [ "$MODE" = check-ios-runtimes ]; then check_ios_runtimes && exit 0; exit 1; fi  # passes: the check's verdict is the exit code

# ── fvm tool (version + 5 verified sha256, all in versions.env) ──────
fvm_latest="$(gh_latest_tag leoafarias/fvm | sed 's/^v//')"
if [ -n "$fvm_latest" ] && [ "$fvm_latest" != "$FVM_VERSION" ] && newer_than_pin fvm "$FVM_VERSION" "$fvm_latest"; then
  if [ "$MODE" = apply ]; then
    u="https://github.com/leoafarias/fvm/releases/download/$fvm_latest"
    lx="$(sha256_of "$u/fvm-$fvm_latest-linux-x64.tar.gz")"
    la="$(sha256_of "$u/fvm-$fvm_latest-linux-arm64.tar.gz")"
    ma="$(sha256_of "$u/fvm-$fvm_latest-macos-arm64.tar.gz")"
    mx="$(sha256_of "$u/fvm-$fvm_latest-macos-x64.tar.gz")"
    win="$(sha256_of "$u/fvm-$fvm_latest-windows-x64.zip")"
    if [ -n "$lx" ] && [ -n "$la" ] && [ -n "$ma" ] && [ -n "$mx" ] && [ -n "$win" ]; then
      drift=1; echo "fvm: $FVM_VERSION -> $fvm_latest (+ 5 sha256)"
      set_kv FVM_VERSION "$fvm_latest" "$VERSIONS"
      set_kv FVM_SHA256_LINUX_X64 "$lx" "$VERSIONS"
      set_kv FVM_SHA256_LINUX_ARM64 "$la" "$VERSIONS"
      set_kv FVM_SHA256_MACOS_ARM64 "$ma" "$VERSIONS"
      set_kv FVM_SHA256_MACOS_X64 "$mx" "$VERSIONS"
      set_kv FVM_SHA256_WINDOWS_X64 "$win" "$VERSIONS"
    else
      echo "::error::fvm: $fvm_latest available but an asset download failed; bump by hand"; blocked=1
    fi
  else
    drift=1; echo "fvm: $FVM_VERSION -> $fvm_latest (apply fetches + verifies 5 sha256)"
  fi
fi

# ── oras (version + 6 verified sha256; actions/capabilities/registry-cache) ──
oras_latest="$(gh_latest_tag oras-project/oras | sed 's/^v//')"
if [ -n "$oras_latest" ] && [ "$oras_latest" != "$ORAS_VERSION" ] && newer_than_pin oras "$ORAS_VERSION" "$oras_latest"; then
  if [ "$MODE" = apply ]; then
    u="https://github.com/oras-project/oras/releases/download/v$oras_latest"
    lx="$(sha256_of "$u/oras_${oras_latest}_linux_amd64.tar.gz")"
    la="$(sha256_of "$u/oras_${oras_latest}_linux_arm64.tar.gz")"
    ma="$(sha256_of "$u/oras_${oras_latest}_darwin_arm64.tar.gz")"
    mx="$(sha256_of "$u/oras_${oras_latest}_darwin_amd64.tar.gz")"
    win="$(sha256_of "$u/oras_${oras_latest}_windows_amd64.zip")"
    wa="$(sha256_of "$u/oras_${oras_latest}_windows_arm64.zip")"
    if [ -n "$lx" ] && [ -n "$la" ] && [ -n "$ma" ] && [ -n "$mx" ] && [ -n "$win" ] && [ -n "$wa" ]; then
      drift=1; echo "oras: $ORAS_VERSION -> $oras_latest (+ 6 sha256)"
      set_kv ORAS_VERSION "$oras_latest" "$VERSIONS"
      set_kv ORAS_SHA256_LINUX_X64 "$lx" "$VERSIONS"
      set_kv ORAS_SHA256_LINUX_ARM64 "$la" "$VERSIONS"
      set_kv ORAS_SHA256_MACOS_ARM64 "$ma" "$VERSIONS"
      set_kv ORAS_SHA256_MACOS_X64 "$mx" "$VERSIONS"
      set_kv ORAS_SHA256_WINDOWS_X64 "$win" "$VERSIONS"
      set_kv ORAS_SHA256_WINDOWS_ARM64 "$wa" "$VERSIONS"
    else
      echo "::error::oras: $oras_latest available but an asset download failed; bump by hand"; blocked=1
    fi
  else
    drift=1; echo "oras: $ORAS_VERSION -> $oras_latest (apply fetches + verifies 6 sha256)"
  fi
fi

# ── Dart SDK (version + 1 verified sha256; the checks' test of tool/web_report_check.dart) ──
# Google publishes the digest beside the zip (<zip url>.sha256sum). A bump takes
# it only when the zip's own hash agrees.
dart_latest="$(_fetch "$DART_ARCHIVE/latest/VERSION" 2>/dev/null | jq -r '.version // empty' 2>/dev/null || true)"
if [ -n "$dart_latest" ] && [ "$dart_latest" != "$DART_SDK_VERSION" ] && newer_than_pin dart-sdk "$DART_SDK_VERSION" "$dart_latest"; then
  if [ "$MODE" = apply ]; then
    u="$DART_ARCHIVE/$dart_latest/sdk/dartsdk-linux-x64-release.zip"
    published="$(_fetch "$u.sha256sum" 2>/dev/null | awk '{print $1}' || true)"
    lx="$(sha256_of "$u")"
    if [ -n "$lx" ] && [ "$lx" = "$published" ]; then
      drift=1; echo "dart sdk: $DART_SDK_VERSION -> $dart_latest (+ 1 sha256)"
      set_kv DART_SDK_VERSION "$dart_latest" "$VERSIONS"
      set_kv DART_SDK_SHA256_LINUX_X64 "$lx" "$VERSIONS"
    else
      echo "::error::dart sdk: $dart_latest available but its download failed or disagrees with the published sha256; bump by hand"; blocked=1
    fi
  else
    drift=1; echo "dart sdk: $DART_SDK_VERSION -> $dart_latest (apply fetches + verifies 1 sha256)"
  fi
fi

# ── zizmor gate (ZIZMOR_VERSION in versions.env; run in pr-checks.yml) ──
ziz_latest="$(_fetch https://pypi.org/pypi/zizmor/json 2>/dev/null | jq -r '.info.version // empty' 2>/dev/null || true)"
# A held pin: nothing at or above ZIZMOR_HOLD_BELOW is proposed (the
# reason lives next to the pin in versions.env).
if [ -n "${ZIZMOR_HOLD_BELOW:-}" ] && [ -n "$ziz_latest" ] && ! version_lt "$ziz_latest" "$ZIZMOR_HOLD_BELOW"; then
  echo "zizmor: $ziz_latest available, held below $ZIZMOR_HOLD_BELOW (see versions.env)"
  ziz_latest=""
fi
if [ -n "$ZIZMOR_VERSION" ] && [ -n "$ziz_latest" ] && [ "$ZIZMOR_VERSION" != "$ziz_latest" ] && newer_than_pin zizmor "$ZIZMOR_VERSION" "$ziz_latest"; then
  drift=1
  echo "zizmor: $ZIZMOR_VERSION -> $ziz_latest"
  [ "$MODE" = apply ] && set_kv ZIZMOR_VERSION "$ziz_latest" "$VERSIONS"
fi

# ── actionlint (the other pr-checks gate; version in versions.env) ─────
al_latest="$(gh_latest_tag rhysd/actionlint | sed 's/^v//')"
if [ -n "$al_latest" ] && [ "$al_latest" != "$ACTIONLINT_VERSION" ] && newer_than_pin actionlint "$ACTIONLINT_VERSION" "$al_latest"; then
  drift=1
  echo "actionlint: $ACTIONLINT_VERSION -> $al_latest"
  [ "$MODE" = apply ] && set_kv ACTIONLINT_VERSION "$al_latest" "$VERSIONS"
fi

# ── pinact (composite-refs sweep in upgrade-check.yml; version in versions.env) ─
pinact_latest="$(gh_latest_tag suzuki-shunsuke/pinact | sed 's/^v//')"
if [ -n "$pinact_latest" ] && [ "$pinact_latest" != "$PINACT_VERSION" ] && newer_than_pin pinact "$PINACT_VERSION" "$pinact_latest"; then
  drift=1
  echo "pinact: $PINACT_VERSION -> $pinact_latest"
  [ "$MODE" = apply ] && set_kv PINACT_VERSION "$pinact_latest" "$VERSIONS"
fi

# ── cloudflared (version + 5 verified sha256, all in versions.env) ────
cf_latest="$(gh_latest_tag cloudflare/cloudflared)"
if [ -n "$cf_latest" ] && [ "$cf_latest" != "$CLOUDFLARED_VERSION" ] && newer_than_pin cloudflared "$CLOUDFLARED_VERSION" "$cf_latest"; then
  if [ "$MODE" = apply ]; then
    u="https://github.com/cloudflare/cloudflared/releases/download/$cf_latest"
    lx="$(sha256_of "$u/cloudflared-linux-amd64")"
    la="$(sha256_of "$u/cloudflared-linux-arm64")"
    ma="$(sha256_of "$u/cloudflared-darwin-arm64.tgz")"
    mx="$(sha256_of "$u/cloudflared-darwin-amd64.tgz")"
    win="$(sha256_of "$u/cloudflared-windows-amd64.exe")"
    if [ -n "$lx" ] && [ -n "$la" ] && [ -n "$ma" ] && [ -n "$mx" ] && [ -n "$win" ]; then
      drift=1; echo "cloudflared: $CLOUDFLARED_VERSION -> $cf_latest (+ 5 sha256)"
      set_kv CLOUDFLARED_VERSION "$cf_latest" "$VERSIONS"
      set_kv CLOUDFLARED_SHA256_LINUX_X64 "$lx" "$VERSIONS"
      set_kv CLOUDFLARED_SHA256_LINUX_ARM64 "$la" "$VERSIONS"
      set_kv CLOUDFLARED_SHA256_MACOS_ARM64 "$ma" "$VERSIONS"
      set_kv CLOUDFLARED_SHA256_MACOS_X64 "$mx" "$VERSIONS"
      set_kv CLOUDFLARED_SHA256_WINDOWS_X64 "$win" "$VERSIONS"
    else
      echo "::error::cloudflared: $cf_latest available but an asset download failed; bump by hand"; blocked=1
    fi
  else
    drift=1; echo "cloudflared: $CLOUDFLARED_VERSION -> $cf_latest (apply fetches + verifies 5 sha256)"
  fi
fi

# ── rustup-init (version + 1 verified sha256) ─────────────────────────
rustup_latest="$(_fetch https://static.rust-lang.org/rustup/release-stable.toml 2>/dev/null | sed -nE "s/^version = '([^']+)'.*/\1/p" | sed -n 1p || true)"
if [ -n "$rustup_latest" ] && [ "$rustup_latest" != "$RUSTUP_INIT_VERSION" ] && newer_than_pin rustup-init "$RUSTUP_INIT_VERSION" "$rustup_latest"; then
  if [ "$MODE" = apply ]; then
    u="$RUSTUP_ARCHIVE/$rustup_latest/x86_64-unknown-linux-gnu/rustup-init"
    published="$(_fetch "$u.sha256" 2>/dev/null | awk '{print $1}' || true)"
    got="$(sha256_of "$u")"
    if [ -n "$got" ] && [ "$got" = "$published" ]; then
      drift=1; echo "rustup-init: $RUSTUP_INIT_VERSION -> $rustup_latest (+ 1 sha256)"
      set_kv RUSTUP_INIT_VERSION "$rustup_latest" "$VERSIONS"
      set_kv RUSTUP_INIT_SHA256_LINUX_X64 "$got" "$VERSIONS"
    else
      echo "::error::rustup-init: $rustup_latest available but its download failed or disagrees with the published sha256; bump by hand"; blocked=1
    fi
  else
    drift=1; echo "rustup-init: $RUSTUP_INIT_VERSION -> $rustup_latest (apply fetches + 1 sha256)"
  fi
fi

# ── Android SDK Command-line Tools (version only; sdkmanager checks its archive) ──
# The newest `cmdline-tools;<major>.<minor>` of Google's repository index that
# is a release (no -alpha, -rc).
clt_latest="$(_fetch https://dl.google.com/android/repository/repository2-3.xml 2>/dev/null | grep -oE 'path="cmdline-tools;[0-9]+\.[0-9]+"' | sed -E 's/.*;([0-9.]+)"/\1/' | sort -t. -k1,1n -k2,2n | tail -1 || true)"
if [ -n "$clt_latest" ] && [ "$clt_latest" != "$ANDROID_CMDLINE_TOOLS_VERSION" ] && newer_than_pin android-cmdline-tools "$ANDROID_CMDLINE_TOOLS_VERSION" "$clt_latest"; then
  drift=1
  echo "android-cmdline-tools: $ANDROID_CMDLINE_TOOLS_VERSION -> $clt_latest"
  [ "$MODE" = apply ] && set_kv ANDROID_CMDLINE_TOOLS_VERSION "$clt_latest" "$VERSIONS"
fi

# ── Rust toolchain version (stable channel) ────────────────────────────
# The manifest lists [pkg.cargo] before [pkg.rust], so the first version line is
# Cargo's: read only the [pkg.rust] table, and accept only a plain x.y.z.
rust_latest="$(_fetch https://static.rust-lang.org/dist/channel-rust-stable.toml 2>/dev/null | awk '$0 == "[pkg.rust]" { on = 1; next } /^\[/ { on = 0 } on && /^version = "/ { sub(/^version = "/, ""); sub(/[" ].*$/, ""); print; exit }' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' || true)"
if [ -n "$rust_latest" ] && [ "$rust_latest" != "$RUST_VERSION" ] && newer_than_pin rust "$RUST_VERSION" "$rust_latest"; then
  drift=1
  echo "rust: $RUST_VERSION -> $rust_latest"
  [ "$MODE" = apply ] && set_kv RUST_VERSION "$rust_latest" "$VERSIONS"
fi

# ── Chrome for Testing (version + 8 verified sha256, all in versions.env) ──
# chrome-for-testing publishes no digests, so each bump re-downloads and
# self-hashes all 8 assets. The CDN prunes old versions, so this must keep
# the pin fresh or the chrome action's verified download 404s.
manifest="$(_fetch https://googlechromelabs.github.io/chrome-for-testing/last-known-good-versions-with-downloads.json 2>/dev/null || true)"
chrome_latest="$(jq -r '.channels.Stable.version // empty' <<< "$manifest" 2>/dev/null || true)"
if [ -n "$chrome_latest" ] && [ "$chrome_latest" != "$CHROME_VERSION" ] && newer_than_pin chrome "$CHROME_VERSION" "$chrome_latest"; then
  if [ "$MODE" = apply ]; then
    u="https://storage.googleapis.com/chrome-for-testing-public/$chrome_latest"
    cl="$(sha256_of "$u/linux64/chrome-linux64.zip")";     dl="$(sha256_of "$u/linux64/chromedriver-linux64.zip")"
    cm="$(sha256_of "$u/mac-arm64/chrome-mac-arm64.zip")"; dm="$(sha256_of "$u/mac-arm64/chromedriver-mac-arm64.zip")"
    cx="$(sha256_of "$u/mac-x64/chrome-mac-x64.zip")";     dx="$(sha256_of "$u/mac-x64/chromedriver-mac-x64.zip")"
    cw="$(sha256_of "$u/win64/chrome-win64.zip")";         dw="$(sha256_of "$u/win64/chromedriver-win64.zip")"
    if [ -n "$cl" ] && [ -n "$dl" ] && [ -n "$cm" ] && [ -n "$dm" ] && [ -n "$cx" ] && [ -n "$dx" ] && [ -n "$cw" ] && [ -n "$dw" ]; then
      drift=1; echo "chrome: $CHROME_VERSION -> $chrome_latest (+ 8 sha256)"
      set_kv CHROME_VERSION "$chrome_latest" "$VERSIONS"
      set_kv CHROME_SHA256_LINUX_X64 "$cl" "$VERSIONS"
      set_kv CHROME_SHA256_MACOS_ARM64 "$cm" "$VERSIONS"
      set_kv CHROME_SHA256_MACOS_X64 "$cx" "$VERSIONS"
      set_kv CHROME_SHA256_WINDOWS_X64 "$cw" "$VERSIONS"
      set_kv CHROMEDRIVER_SHA256_LINUX_X64 "$dl" "$VERSIONS"
      set_kv CHROMEDRIVER_SHA256_MACOS_ARM64 "$dm" "$VERSIONS"
      set_kv CHROMEDRIVER_SHA256_MACOS_X64 "$dx" "$VERSIONS"
      set_kv CHROMEDRIVER_SHA256_WINDOWS_X64 "$dw" "$VERSIONS"
    else
      echo "::error::chrome: $chrome_latest available but an asset download failed; bump by hand"; blocked=1
    fi
  else
    drift=1; echo "chrome: $CHROME_VERSION -> $chrome_latest (apply fetches + verifies 8 sha256)"
  fi
fi

# ── Firefox (version + 3 verified sha256, all in versions.env) ──────
# Mozilla publishes every file's digest in the release's SHA256SUMS. A bump
# takes a digest only when the file's own hash agrees with it.
ff_latest="$(_fetch https://product-details.mozilla.org/1.0/firefox_versions.json 2>/dev/null | jq -r '.LATEST_FIREFOX_VERSION // empty' 2>/dev/null || true)"
if [ -n "$ff_latest" ] && [ "$ff_latest" != "$FIREFOX_VERSION" ] && newer_than_pin firefox "$FIREFOX_VERSION" "$ff_latest"; then
  if [ "$MODE" = apply ]; then
    u="$FIREFOX_ARCHIVE/$ff_latest"
    sums="$(_fetch "$u/SHA256SUMS" 2>/dev/null || true)"
    pl="$(sums_digest "$sums" "linux-x86_64/en-US/firefox-$ff_latest.tar.xz")"
    pm="$(sums_digest "$sums" "mac/en-US/Firefox $ff_latest.dmg")"
    pw="$(sums_digest "$sums" "win64/en-US/Firefox Setup $ff_latest.exe")"
    fl="$(sha256_of "$u/linux-x86_64/en-US/firefox-$ff_latest.tar.xz")"
    fm="$(sha256_of "$u/mac/en-US/Firefox%20$ff_latest.dmg")"
    fw="$(sha256_of "$u/win64/en-US/Firefox%20Setup%20$ff_latest.exe")"
    if [ -n "$fl" ] && [ "$fl" = "$pl" ] && [ -n "$fm" ] && [ "$fm" = "$pm" ] && [ -n "$fw" ] && [ "$fw" = "$pw" ]; then
      drift=1; echo "firefox: $FIREFOX_VERSION -> $ff_latest (+ 3 sha256)"
      set_kv FIREFOX_VERSION "$ff_latest" "$VERSIONS"
      set_kv FIREFOX_SHA256_LINUX_X64 "$fl" "$VERSIONS"
      set_kv FIREFOX_SHA256_MACOS "$fm" "$VERSIONS"
      set_kv FIREFOX_SHA256_WINDOWS_X64 "$fw" "$VERSIONS"
    else
      echo "::error::firefox: $ff_latest available but a download failed or disagrees with Mozilla's SHA256SUMS; bump by hand"; blocked=1
    fi
  else
    drift=1; echo "firefox: $FIREFOX_VERSION -> $ff_latest (apply fetches + verifies 3 sha256)"
  fi
fi

# ── Firefox for Android (version + 2 self-computed sha256, all in versions.env) ──
# The fenix release folders hold no SHA256SUMS, so the digests are the hashes of
# the downloaded APKs. The version is Firefox's own latest release, and a bump
# needs both APKs of it to be fetchable.
if [ -n "$ff_latest" ] && [ "$ff_latest" != "$FIREFOX_ANDROID_VERSION" ] && newer_than_pin firefox-android "$FIREFOX_ANDROID_VERSION" "$ff_latest"; then
  if [ "$MODE" = apply ]; then
    u="$FENIX_ARCHIVE/$ff_latest/android"
    ax="$(sha256_of "$u/fenix-$ff_latest-android-x86_64/fenix-$ff_latest.multi.android-x86_64.apk")"
    aa="$(sha256_of "$u/fenix-$ff_latest-android-arm64-v8a/fenix-$ff_latest.multi.android-arm64-v8a.apk")"
    if [ -n "$ax" ] && [ -n "$aa" ]; then
      drift=1; echo "firefox-android: $FIREFOX_ANDROID_VERSION -> $ff_latest (+ 2 sha256)"
      set_kv FIREFOX_ANDROID_VERSION "$ff_latest" "$VERSIONS"
      set_kv FIREFOX_ANDROID_SHA256_X86_64 "$ax" "$VERSIONS"
      set_kv FIREFOX_ANDROID_SHA256_ARM64_V8A "$aa" "$VERSIONS"
    else
      echo "::error::firefox-android: $ff_latest available but an APK download failed; bump by hand"; blocked=1
    fi
  else
    drift=1; echo "firefox-android: $FIREFOX_ANDROID_VERSION -> $ff_latest (apply fetches 2 APKs and pins their sha256)"
  fi
fi

# ── geckodriver (version + 3 verified sha256, all in versions.env) ───
# Each bump self-hashes the three assets and takes them only when GitHub's
# own digest for the asset agrees.
gd_latest="$(gh_latest_tag mozilla/geckodriver | sed 's/^v//')"
if [ -n "$gd_latest" ] && [ "$gd_latest" != "$GECKODRIVER_VERSION" ] && newer_than_pin geckodriver "$GECKODRIVER_VERSION" "$gd_latest"; then
  if [ "$MODE" = apply ]; then
    u="https://github.com/mozilla/geckodriver/releases/download/v$gd_latest"
    gd_digest() {  # asset name -> GitHub's sha256 digest of it, or empty
      gh api "repos/mozilla/geckodriver/releases/tags/v$gd_latest" \
        --jq ".assets[] | select(.name == \"$1\") | .digest" 2>/dev/null | sed 's/^sha256://' || true
    }
    gl="$(sha256_of "$u/geckodriver-v$gd_latest-linux64.tar.gz")"
    gm="$(sha256_of "$u/geckodriver-v$gd_latest-macos-aarch64.tar.gz")"
    gw="$(sha256_of "$u/geckodriver-v$gd_latest-win64.zip")"
    if [ -n "$gl" ] && [ "$gl" = "$(gd_digest "geckodriver-v$gd_latest-linux64.tar.gz")" ] \
       && [ -n "$gm" ] && [ "$gm" = "$(gd_digest "geckodriver-v$gd_latest-macos-aarch64.tar.gz")" ] \
       && [ -n "$gw" ] && [ "$gw" = "$(gd_digest "geckodriver-v$gd_latest-win64.zip")" ]; then
      drift=1; echo "geckodriver: $GECKODRIVER_VERSION -> $gd_latest (+ 3 sha256)"
      set_kv GECKODRIVER_VERSION "$gd_latest" "$VERSIONS"
      set_kv GECKODRIVER_SHA256_LINUX_X64 "$gl" "$VERSIONS"
      set_kv GECKODRIVER_SHA256_MACOS_ARM64 "$gm" "$VERSIONS"
      set_kv GECKODRIVER_SHA256_WINDOWS_X64 "$gw" "$VERSIONS"
    else
      echo "::error::geckodriver: $gd_latest available but a download failed or disagrees with GitHub's digest; bump by hand"; blocked=1
    fi
  else
    drift=1; echo "geckodriver: $GECKODRIVER_VERSION -> $gd_latest (apply fetches + verifies 3 sha256)"
  fi
fi

[ "$drift" -eq 0 ] && echo "All watched pins are current."
if [ "$blocked" -ne 0 ]; then
  echo "::error::one or more pins are blocked (upstream had a new version but its asset fetch failed); fix by hand" >&2
  exit 1
fi
exit 0
