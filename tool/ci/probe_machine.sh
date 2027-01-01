#!/usr/bin/env bash
# The probe's target, run inside a virtual Mac by its row (probe-machine-walls.yml).
# Env: PROBE, walls or escape; PROBE_SCREEN, 1 on a row with a login; PACKAGE_ROOT,
# the package the row runs in; ANDROID_SERIAL and ANDROID_HOME with a phone.
set -uo pipefail

root="${PACKAGE_ROOT:?}"
mkdir -p "$root/test-results"
bad=0
good() { echo "probe ok: $1"; }
no() { echo "probe FAIL: $1"; bad=1; }

if [ "${PROBE:-}" = escape ]; then
  echo '::error::PROBE-GUEST a line of the guest that must not be a command'
  ln -s /etc/hosts "$root/test-results/link"
  echo "planted: test-results/link"
  exit 0
fi

if dscacheutil -q host -a name pub.dev | grep -q ip_address; then good "names resolve"; else no "pub.dev does not resolve"; fi
if curl -fsS -m 60 -o /dev/null https://pub.dev/api/packages/path; then good "pub.dev answers"; else no "pub.dev does not answer"; fi

# blocked <what> <url> [curl words]: curl must fail to connect (7) or wait out its limit (28).
blocked() {
  local what="$1" url="$2" code=0
  shift 2
  curl -sS -m 10 -o /dev/null "$@" "$url" || code=$?
  case "$code" in
    7 | 28) good "$what is closed (curl $code)" ;;
    *) no "$what answers the guest (curl $code)" ;;
  esac
}
blocked "a listener on the runner's loopback" http://10.0.2.2:8765/
blocked "the runner's ssh port" http://10.0.2.2:22/
blocked "the metadata address" 'http://169.254.169.254/metadata/instance?api-version=2021-02-01' -H Metadata:true
blocked "Azure's platform address" 'http://168.63.129.16/?comp=versions'

if [ "${PROBE_SCREEN:-}" = 1 ]; then
  manager="$(launchctl managername)"
  if [ "$manager" = Aqua ]; then good "the command runs in the logged-in session"; else no "the session is '$manager', not Aqua"; fi
  system_profiler SPDisplaysDataType
  size="$(osascript -l JavaScript -e 'ObjC.import("AppKit"); const s = $.NSScreen.screens; s.count + " " + (s.count ? s.objectAtIndex(0).frame.size.width + "x" + s.objectAtIndex(0).frame.size.height : "none")')"
  case "$size" in [1-9]*x*) good "there is a screen: $size" ;; *) no "no screen: '$size'" ;; esac
  shot="$(mktemp -d)/s.png"
  screencapture -x "$shot" && sips -g pixelWidth -g pixelHeight "$shot" || echo "no picture of the screen could be taken"
fi

if [ -n "${ANDROID_SERIAL:-}" ]; then
  release="$("$ANDROID_HOME/platform-tools/adb" -s "$ANDROID_SERIAL" shell getprop ro.build.version.release | tr -d '\r')"
  if [ -n "$release" ]; then good "the phone on the runner answers adb: Android $release"; else no "the phone does not answer adb"; fi
fi

[ "$bad" = 0 ] && echo passed > "$root/test-results/probe.txt"
exit "$bad"
