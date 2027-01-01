#!/usr/bin/env bash
# Tests: tool/ci/check_phone_browser.sh
# Offline: a stub Dart prints what a suite would print (STUB_AGENT is the user
# agent it reports) and a stub adb answers the package list and its version.
# Covers: each phone passes with the agent of its own browser and fails with
# another's; an Android emulator without the browser's package fails with what
# the row lacks, and one that never answers fails at PHONE_ANSWER_LIMIT; the version of the package is printed; a suite that did not
# pass, and an unknown phone, fail.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/dart" <<'STUB'
#!/usr/bin/env bash
[ "$1" != test ] || {
  echo "phone-browser-ua: $STUB_AGENT"
  [ -n "${STUB_NO_PASS:-}" ] || echo "All tests passed!"
  [ -z "${STUB_DART_HANG:-}" ] || sleep 30
  exit "${STUB_DART_EXIT:-0}"
}
exit 0
STUB
# adb lists the packages in STUB_PACKAGES and answers a version for dumpsys.
cat > "$dir/adb" <<'STUB'
#!/usr/bin/env bash
case "$*" in *"${STUB_ADB_HANG:-no call}"*) sleep 30 ;; esac
[ -z "${STUB_ADB_FAIL:-}" ] || { echo "adb: no devices" >&2; exit 1; }
case "$*" in
  *"pm list packages "*) for p in ${STUB_PACKAGES:-}; do printf 'package:%s\r\n' "$p"; done ;;
  *"dumpsys package "*) printf '    versionCode=1 minSdk=24\r\n    versionName=%s\r\n' "${STUB_VERSION:-}" ;;
esac
exit 0
STUB
chmod +x "$dir/dart" "$dir/adb"

chrome_ua='Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36'
firefox_ua='Mozilla/5.0 (Android 15; Mobile; rv:162.0) Gecko/162.0 Firefox/162.0'
safari_ua='Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1'

# check <expected exit> [VAR=value...]: output in $dir/out.
check() {
  local want="$1" status=0
  shift
  env -u IOS_SIMULATOR_UDID PHONE_DART="$dir/dart" PHONE_ADB="$dir/adb" "$@" bash "$here/check_phone_browser.sh" > "$dir/out" 2>&1 || status=$?
  [ "$status" = "$want" ] || { cat "$dir/out" >&2; fail "exit $status, expected $want for: $*"; }
}
says() { grep -F -- "$1" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "the output lacks: $1"; }; }

check 0 PHONE=iphone-safari STUB_AGENT="$safari_ua"
says "phone-browser: iphone-safari ran the suite"
ok "iphone-safari passes with an iPhone agent and looks at no package"

check 0 PHONE=x86sim-safari STUB_AGENT="$safari_ua"
says "phone-browser: iphone-safari ran the suite"
ok "x86sim-safari runs the iphone-safari platform"

printf '#!/usr/bin/env bash\necho "a page is lost"\nexit "${STUB_LOST_EXIT:-0}"\n' > "$dir/lost"
check 0 PHONE=iphone-safari STUB_AGENT="$safari_ua" IOS_SIMULATOR_UDID=UDID-1 PHONE_LOST_PAGE="$dir/lost"
says "a page is lost"
check 1 PHONE=iphone-safari STUB_AGENT="$safari_ua" IOS_SIMULATOR_UDID=UDID-1 PHONE_LOST_PAGE="$dir/lost" STUB_LOST_EXIT=1
check 0 PHONE=iphone-safari STUB_AGENT="$safari_ua" PHONE_LOST_PAGE="$dir/lost"
if grep -F "a page is lost" "$dir/out" > /dev/null; then fail "a page was lost on a simulator no row names"; fi
ok "on a row's simulator a page is lost on purpose after the suite, and a cause that is not named fails the check"

check 0 PHONE=android-chrome STUB_AGENT="$chrome_ua" STUB_PACKAGES="com.android.chrome com.google.android.webview" STUB_VERSION=124.0.6367.54
says "phone-browser: com.android.chrome version 124.0.6367.54"
says "phone-browser: android-chrome ran the suite"
ok "android-chrome passes with Chrome's agent and prints Chrome's version"

check 0 PHONE=android-firefox STUB_AGENT="$firefox_ua" STUB_PACKAGES="org.mozilla.firefox" STUB_VERSION=162.0
says "phone-browser: org.mozilla.firefox version 162.0"
ok "android-firefox passes with Firefox's agent and prints Firefox's version"

check 1 PHONE=android-chrome STUB_AGENT="$chrome_ua" STUB_PACKAGES="com.google.android.webview"
says "the emulator has no com.android.chrome, so android-chrome cannot run; the emulator's image must carry Chrome: the row's android-emulator-image is google_apis"
check 1 PHONE=android-firefox STUB_AGENT="$firefox_ua" STUB_PACKAGES="com.android.chrome"
says "the emulator has no org.mozilla.firefox, so android-firefox cannot run; the row's android-emulator-firefox: true installs it"
check 1 PHONE=android-chrome STUB_AGENT="$chrome_ua" STUB_PACKAGES="com.android.chrome" STUB_ADB_FAIL=1
says "adb could not list the emulator's packages"
check 1 PHONE=android-chrome STUB_AGENT="$chrome_ua" STUB_PACKAGES="com.android.chrome" STUB_VERSION=
says "the version of com.android.chrome could not be read"
ok "a missing package fails with what the row lacks, an unreadable version fails"

check 1 PHONE=android-chrome STUB_AGENT="$firefox_ua" STUB_PACKAGES="com.android.chrome" STUB_VERSION=1
says "no \"Chrome/\" in its user agent"
check 1 PHONE=android-firefox STUB_AGENT="$chrome_ua" STUB_PACKAGES="org.mozilla.firefox" STUB_VERSION=1
says "no \"Firefox/\" in its user agent"
check 1 PHONE=android-chrome STUB_AGENT="$safari_ua Chrome/1 Firefox/2" STUB_PACKAGES="com.android.chrome" STUB_VERSION=1
says "no \"Android\" in its user agent"
check 1 PHONE=android-chrome STUB_AGENT="Android Chrome/1 Firefox/2" STUB_PACKAGES="com.android.chrome" STUB_VERSION=1
says "\"Firefox\" is in its user agent"
check 1 PHONE=android-firefox STUB_AGENT="Android Firefox/1 Chrome/2" STUB_PACKAGES="org.mozilla.firefox" STUB_VERSION=1
says "\"Chrome/\" is in its user agent"
check 1 PHONE=iphone-safari STUB_AGENT="$chrome_ua"
says "no \"iPhone\" in its user agent"
ok "an agent of another browser, or one without Android, fails"

check 1 PHONE=android-chrome STUB_AGENT="$chrome_ua" STUB_PACKAGES="com.android.chrome" STUB_VERSION=1 STUB_NO_PASS=1
says "the test program did not say the tests passed"
check 1 PHONE=android-chrome STUB_AGENT="$chrome_ua" STUB_PACKAGES="com.android.chrome" STUB_VERSION=1 STUB_DART_EXIT=1
says "the suite failed on android-chrome (exit 1)"
check 1 PHONE=fridge STUB_AGENT=x
says "no phone named fridge; the phones are: iphone-safari, android-chrome, android-firefox"
ok "a suite that did not pass and an unknown phone fail"

SECONDS=0
check 1 PHONE=android-chrome STUB_AGENT="$chrome_ua" STUB_PACKAGES="com.android.chrome" STUB_VERSION=1 STUB_DART_HANG=1 PHONE_LIMIT=0.5
[ "$SECONDS" -lt 20 ] || fail "a suite that never ended was not ended at PHONE_LIMIT ($SECONDS s)"
says "the suite did not end on android-chrome within 0.5s"
ok "a suite that never ends is ended at PHONE_LIMIT and the run fails naming the phone"

for call in "pm list packages" "dumpsys package"; do
  SECONDS=0
  check 1 PHONE=android-chrome STUB_AGENT="$chrome_ua" STUB_PACKAGES="com.android.chrome" STUB_VERSION=1 STUB_ADB_HANG="$call" PHONE_ANSWER_LIMIT=0.5
  [ "$SECONDS" -lt 15 ] || fail "'$call' was not ended at PHONE_ANSWER_LIMIT ($SECONDS s)"
  says "$call com.android.chrome' did not end in 0.5 seconds"
done
ok "an emulator that never answers fails the run at PHONE_ANSWER_LIMIT, naming the call"

echo "check_phone_browser_test: all cases pass"
