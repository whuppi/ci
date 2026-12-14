#!/usr/bin/env bash
# Proves tool/ci/apt_install.sh offline: stubs of sudo and apt-get
# stand on PATH, and the apt-get stub fails for as long as a mirror named
# "slow" is in the list, the way a fetch that ran past its limit does. Covers
# a first attempt that works, a slow mirror that is left for the next one by
# its priority and not its position, files kept between attempts by a download
# that is tried again, a list with one mirror, a runner with no list, three
# failed attempts, a failed index of a source the packages do not need, and
# no package named. Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

mkdir -p "$dir/bin"
cat > "$dir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
exec "$@"
STUB
cat > "$dir/bin/apt-get" <<'STUB'
#!/usr/bin/env bash
echo "apt-get $*" >> "$CALLS"
case " $* " in *" --no-download "*) exit 0 ;; esac
case " $* " in *" update "*) [ "${HANG:-}" = update ] && sleep 30; [ "${INDEX_FAILS:-}" = 1 ] && exit 100 ;; esac
case " $* " in *" --download-only "*) [ "${HANG:-}" = download ] && sleep 30 ;; esac
if [ -f "$APT_MIRRORS" ] && grep slow "$APT_MIRRORS" >/dev/null; then exit 124; fi
[ "${ALWAYS_FAIL:-}" = 1 ] && exit 100
exit 0
STUB
chmod +x "$dir/bin/"*

fail() { echo "FAIL: $1" >&2; exit 1; }
run() { # run <expected exit> <package>...; output in $dir/out, calls in $dir/calls
  local want="$1"; shift
  : > "$dir/calls"
  local got=0
  PATH="$dir/bin:$PATH" CALLS="$dir/calls" APT_MIRRORS="$dir/mirrors" \
    bash "$here/apt_install.sh" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want ($*)"; }
}
count() { grep -c -- "$1" "$dir/calls" || true; }

# 1. A healthy mirror: one index, one download, one install with no download.
printf 'http://fast.example/ubuntu/\tpriority:1\nhttp://other.example/ubuntu/\tpriority:2\n' > "$dir/mirrors"
run 0 xvfb ninja-build
[ "$(count 'apt-get .* update')" = 1 ] || fail "healthy: one update expected"
[ "$(count 'install -y --download-only xvfb ninja-build')" = 1 ] || fail "healthy: one download expected"
[ "$(count 'install -y --no-download xvfb ninja-build')" = 1 ] || fail "healthy: one install expected"
[ "$(grep -c . "$dir/mirrors")" = 2 ] || fail "healthy: the mirror list must stay whole"

# 2. The slow mirror is the one apt tries first by priority, and stands second
#    in the file: it is the line that goes, and the next attempt installs.
printf 'http://other.example/ubuntu/\tpriority:2\nhttp://slow.example/ubuntu/\tpriority:1\n' > "$dir/mirrors"
run 0 libgtk-3-dev
[ "$(cat "$dir/mirrors")" = "$(printf 'http://other.example/ubuntu/\tpriority:2')" ] || fail "slow: the wrong line left the list"
grep -q "leaving mirror http://slow.example/ubuntu/" "$dir/out" || fail "slow: the mirror left is not named"
[ "$(count 'apt-get .* update')" = 2 ] || fail "slow: two updates expected"
[ "$(count 'install -y --no-download libgtk-3-dev')" = 1 ] || fail "slow: one install expected"

# 3. No priorities: the first line is the one apt tries first.
printf 'http://slow.example/ubuntu/\nhttp://other.example/ubuntu/\n' > "$dir/mirrors"
run 0 xvfb
[ "$(cat "$dir/mirrors")" = "http://other.example/ubuntu/" ] || fail "no priority: the first line must go"

# 4. One mirror and it is slow: nothing to move to, three attempts, exit 1,
#    the list untouched, no install.
printf 'http://slow.example/ubuntu/\tpriority:1\n' > "$dir/mirrors"
run 1 xvfb
[ "$(count 'apt-get .* update')" = 3 ] || fail "one mirror: three attempts expected"
[ "$(count 'no-download')" = 0 ] || fail "one mirror: nothing may be installed"
[ "$(grep -c . "$dir/mirrors")" = 1 ] || fail "one mirror: the list must keep its last line"
grep -q "no other mirror to move to" "$dir/out" || fail "one mirror: the reason is not printed"

# 5. A runner with no mirror list (arm, another image): plain retries.
rm "$dir/mirrors"
ALWAYS_FAIL=1 run 1 xvfb
[ "$(count 'apt-get .* update')" = 3 ] || fail "no list: three attempts expected"
[ ! -e "$dir/mirrors" ] || fail "no list: none may be created"
run 0 xvfb

# 6. The index of a source the packages do not come from fails (exit 100, not
#    a limit): the download still runs and the install succeeds on the first
#    attempt, with the mirror list whole.
printf 'http://fast.example/ubuntu/\tpriority:1\nhttp://other.example/ubuntu/\tpriority:2\n' > "$dir/mirrors"
INDEX_FAILS=1 run 0 xvfb
[ "$(count 'apt-get .* update')" = 1 ] || fail "failed index: one update expected"
[ "$(count 'install -y --no-download xvfb')" = 1 ] || fail "failed index: the install must run"
[ "$(grep -c . "$dir/mirrors")" = 2 ] || fail "failed index: no mirror may leave the list"
grep -q "the index of a source failed (exit 100)" "$dir/out" || fail "failed index: it is not said"

# 7. The index runs past its limit: the limit ends it, the mirror is moved on
#    from, and after three attempts the install fails without a download.
printf 'http://fast.example/ubuntu/\tpriority:1\nhttp://other.example/ubuntu/\tpriority:2\n' > "$dir/mirrors"
SECONDS=0
HANG=update APT_UPDATE_LIMIT=0.2 run 1 xvfb
[ "$SECONDS" -lt 20 ] || fail "index limit: the hung index was not ended in time"
[ "$(count 'apt-get .* update')" = 3 ] || fail "index limit: three attempts expected"
[ "$(count 'download-only')" = 0 ] || fail "index limit: no download may run after a hung index"
grep -q "index 0.2s" "$dir/out" || fail "index limit: the limit is not named"

# 8. The download runs past its limit: it is ended, and the install never runs.
printf 'http://fast.example/ubuntu/\tpriority:1\n' > "$dir/mirrors"
SECONDS=0
HANG=download APT_DOWNLOAD_LIMIT=0.2 run 1 xvfb
[ "$SECONDS" -lt 20 ] || fail "download limit: the hung download was not ended in time"
[ "$(count 'install -y --download-only xvfb')" = 3 ] || fail "download limit: three download attempts expected"
[ "$(count 'no-download')" = 0 ] || fail "download limit: nothing may be installed"
grep -q "download 0.2s" "$dir/out" || fail "download limit: the limit is not named"

# 9. The dpkg lock limit reaches apt-get as its lock timeout.
printf 'http://fast.example/ubuntu/\tpriority:1\n' > "$dir/mirrors"
APT_LOCK_LIMIT=0.2 run 0 xvfb
[ "$(count 'DPkg::Lock::Timeout=0.2')" -ge 1 ] || fail "lock limit: apt-get was not given the limit"

# 10. No package named.
run 2

echo "apt_install_test: all cases pass"
