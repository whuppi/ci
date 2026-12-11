#!/usr/bin/env bash
# Tests: tool/sdk_floor.sh
# Proves tool/sdk_floor.sh offline: a fake archive of three SDKs (3.11, 3.10
# and 3.9, the first two with an older patch beside the newest) whose `dart` is
# a script, served by a fetch program that copies from a folder. The command
# passes on 3.11 and 3.10 and fails on 3.9. Covers the lines printed, the floor,
# the first failure and its 40-line output tail, the lower bound rewritten in
# the copy only, the copy holding tracked files only and no pubspec.lock, the
# SDK first on PATH, a wrong sha256 refused, a cached SDK not fetched twice,
# a pubspec with no bound refused, `--stop-at` and `--from` respected, the
# `make` argument appended, a caret bound, and Windows refused.
# Needs zip, unzip, git and make. Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
tool="$(dirname "$here")/sdk_floor.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The archive: <dir>/archive/<version>/dartsdk-macos-arm64-release.zip and its .sha256sum.
# The fake dart prints the version it stands for.
mkdir -p "$dir/archive" "$dir/build"
printf '3.11.2\n3.11.1\n3.10.5\n3.10.0\n3.9.4\n3.9.0\n3.8.1\n' > "$dir/releases.txt"
for v in 3.11.2 3.10.5 3.9.4 3.8.1; do
  mkdir -p "$dir/build/$v/dart-sdk/bin" "$dir/archive/$v"
  printf '#!/usr/bin/env bash\necho "Dart SDK version: %s (stable)"\n' "$v" > "$dir/build/$v/dart-sdk/bin/dart"
  chmod +x "$dir/build/$v/dart-sdk/bin/dart"
  (cd "$dir/build/$v" && zip -qr "$dir/archive/$v/dartsdk-macos-arm64-release.zip" dart-sdk)
  sum=$(shasum -a 256 < "$dir/archive/$v/dartsdk-macos-arm64-release.zip" | awk '{print $1}')
  printf '%s *dartsdk-macos-arm64-release.zip\n' "$sum" > "$dir/archive/$v/dartsdk-macos-arm64-release.zip.sha256sum"
done

# The fetch program: copies the file the URL names from the archive and logs the URL.
cat > "$dir/fetch.sh" <<'FETCH'
#!/usr/bin/env bash
set -euo pipefail
echo "$1" >> "$FETCH_LOG"
rest="${1#https://storage.googleapis.com/dart-archive/channels/stable/release/}"
[ "$rest" != "$1" ] || { echo "fetch stub: unexpected url $1" >&2; exit 1; }
version="${rest%%/*}"
cp "$ARCHIVE/$version/${rest##*/}" "$2"
FETCH
chmod +x "$dir/fetch.sh"
printf '#!/usr/bin/env bash\ncase "$1" in -s) echo Darwin ;; -m) echo arm64 ;; esac\n' > "$dir/uname_mac.sh"
printf '#!/usr/bin/env bash\ncase "$1" in -s) echo MINGW64_NT-10.0 ;; -m) echo x86_64 ;; esac\n' > "$dir/uname_win.sh"
chmod +x "$dir/uname_mac.sh" "$dir/uname_win.sh"

# The package: a git repo with one tracked file the command reads, one
# untracked file it must not see, and a pubspec.lock that must be dropped.
pkg="$dir/pkg"
mkdir -p "$pkg"
git -C "$pkg" init -q
cat > "$pkg/pubspec.yaml" <<'PUB'
name: demo
version: 1.0.0
environment:
  sdk: ">=3.11.0 <4.0.0"
dependencies:
  flutter:
    sdk: flutter
PUB
printf 'lock\n' > "$pkg/pubspec.lock"
printf '.PHONY: show\nshow:\n\t@echo "dart=$(DART)"; exit 1\n' > "$pkg/Makefile"
cat > "$pkg/check.sh" <<'CHECK'
#!/usr/bin/env bash
# Passes on 3.11 and 3.10; fails on 3.9 after 45 lines.
echo "bound: $(grep 'sdk: ' pubspec.yaml | sed -n 1p)" >> "$SEEN_LOG"
[ ! -e pubspec.lock ] || { echo "pubspec.lock was copied" >> "$SEEN_LOG"; }
[ ! -e untracked.txt ] || { echo "untracked.txt was copied" >> "$SEEN_LOG"; }
echo "on path: $(dart --version)" >> "$SEEN_LOG"
case "$("$DART" --version)" in
  *3.9.*) seq 1 45; echo "Error: needs a newer SDK than 3.9"; exit 3 ;;
esac
CHECK
chmod +x "$pkg/check.sh"
git -C "$pkg" add pubspec.yaml pubspec.lock Makefile check.sh
printf 'x\n' > "$pkg/untracked.txt"

export ARCHIVE="$dir/archive" FETCH_LOG="$dir/fetch.log" SEEN_LOG="$dir/seen.log"
export SDK_FLOOR_CACHE="$dir/cache" SDK_FLOOR_FETCH="$dir/fetch.sh"
export SDK_FLOOR_RELEASES="$dir/releases.txt" SDK_FLOOR_UNAME="$dir/uname_mac.sh"

run() { # run <expected exit> <args>...; output in $dir/out and $dir/err
  local want="$1" got=0
  shift
  (cd "$pkg" && bash "$tool" "$@") > "$dir/out" 2> "$dir/err" || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" "$dir/err" >&2; fail "exit $got, expected $want ($*)"; }
}
has() { grep -qxF -- "$1" "$dir/out" || { cat "$dir/out" >&2; fail "missing line: $1"; }; }

# 1. The main run: newest patch of each minor, pass, pass, FAIL, with the tail.
: > "$FETCH_LOG"; : > "$SEEN_LOG"
run 0 -- ./check.sh
has "3.11.2: pass"
has "3.10.5: pass"
has "3.9.4: FAIL (exit 3)"
has "floor: 3.10.5"
has "first failure: 3.9.4"
! grep -qE "3\.11\.1|3\.10\.0|3\.9\.0|3\.8" "$dir/out" || fail "an older patch or a release below the first failure was run"
has "Error: needs a newer SDK than 3.9"
has "7"
! grep -qx "6" "$dir/out" || fail "the tail holds more than 40 lines of output"
ok "passes, the floor, the first failure and a 40-line tail"

# 2. The copy: bound rewritten, no lock, no untracked file, SDK first on PATH.
grep -qF 'bound:   sdk: ">=3.11.2 <4.0.0"' "$SEEN_LOG" || { cat "$SEEN_LOG" >&2; fail "the bound was not moved to 3.11.2 with the upper bound kept"; }
grep -qF 'bound:   sdk: ">=3.9.4 <4.0.0"' "$SEEN_LOG" || fail "the bound was not moved to 3.9.4"
! grep -q "was copied" "$SEEN_LOG" || { cat "$SEEN_LOG" >&2; fail "the copy holds more than the tracked files, or a lock"; }
grep -qF "on path: Dart SDK version: 3.10.5 (stable)" "$SEEN_LOG" || fail "the SDK is not first on PATH"
grep -qF '">=3.11.0 <4.0.0"' "$pkg/pubspec.yaml" || fail "the package's own pubspec was changed"
[ -f "$pkg/pubspec.lock" ] || fail "the package's own pubspec.lock was removed"
ok "the copy moves the bound, drops the lock, leaves the package alone"

# 3. A second run takes every SDK from the cache.
zips=$(grep -c 'sdk/dartsdk-macos-arm64-release.zip$' "$FETCH_LOG" || true)
[ "$zips" = 3 ] || { cat "$FETCH_LOG" >&2; fail "the first run did not fetch each zip once"; }
: > "$FETCH_LOG"
run 0 -- ./check.sh
[ ! -s "$FETCH_LOG" ] || { cat "$FETCH_LOG" >&2; fail "a cached SDK was fetched again"; }
ok "a cached SDK is not fetched twice"

# 4. --stop-at: nothing below it runs, and no failure is reported.
run 0 --stop-at 3.10 -- ./check.sh
has "floor: at or below 3.10"
! grep -q "3.9" "$dir/out" || fail "--stop-at 3.10 ran 3.9"
ok "--stop-at is respected"

# 5. --from starts lower than the pubspec's bound.
run 0 --from 3.10 -- ./check.sh
! grep -q "3.11" "$dir/out" || fail "--from 3.10 ran 3.11"
has "floor: 3.10.5"
ok "--from is respected"

# 6. A command that fails on the first SDK has no floor.
run 0 -- sh -c 'exit 4'
has "3.11.2: FAIL (exit 4)"
has "floor: none (the newest release already fails)"
has "first failure: 3.11.2"
ok "a failure on the first SDK says there is no floor"

# 7. `make` gets DART=<sdk>/bin/dart as its last argument.
run 0 -- make show
has "dart=$dir/cache/3.11.2/dart-sdk/bin/dart"
ok "make is given DART as its last argument"

# 8. A caret bound is rewritten and its upper bound kept.
cat > "$pkg/pubspec.yaml" <<'PUB'
name: demo
environment:
  sdk: ^3.10.0
PUB
: > "$SEEN_LOG"
run 0 --stop-at 3.10 -- ./check.sh
grep -qF 'bound:   sdk: ^3.10.5' "$SEEN_LOG" || { cat "$SEEN_LOG" >&2; fail "the caret bound was not moved to 3.10.5"; }
has "3.10.5: pass"
ok "a caret bound is read and moved"

# 9. No bound: refused with a reason.
printf 'name: demo\nenvironment:\n  sdk: flutter\n' > "$pkg/pubspec.yaml"
run 2 -- ./check.sh
grep -q "no sdk lower bound" "$dir/err" || fail "no bound: the reason is missing"
ok "a pubspec with no lower bound is refused"

# 10. A wrong sha256 is refused, and nothing of it is cached.
printf 'name: demo\nenvironment:\n  sdk: ">=3.8.0 <4.0.0"\n' > "$pkg/pubspec.yaml"
printf '%064d *dartsdk-macos-arm64-release.zip\n' 0 > "$dir/archive/3.8.1/dartsdk-macos-arm64-release.zip.sha256sum"
run 1 --from 3.8 -- ./check.sh
grep -q "HASH MISMATCH for 3.8.1" "$dir/err" || fail "wrong sha256: the reason is missing"
[ ! -e "$dir/cache/3.8.1" ] || fail "a SDK with a wrong sha256 was cached"
ok "a wrong sha256 is refused"

# 11. Usage errors and Windows.
run 2 ./check.sh
grep -q "unknown argument" "$dir/err" || fail "no --: the reason is missing"
run 2 --
grep -q "no command" "$dir/err" || fail "no command: the reason is missing"
run 2 --from 3.x -- true
SDK_FLOOR_UNAME="$dir/uname_win.sh" run 2 -- true
grep -q "only macOS and Linux" "$dir/err" || fail "windows: the reason is missing"
ok "usage errors and Windows are refused"

echo "sdk_floor_test: all cases pass"
