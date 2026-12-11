#!/usr/bin/env bash
# Proves leave_silent_mirror.sh offline, with a stub for the install script, the listener and dpkg.
#
# The script decides three things after the install: it said it left the silent
# mirror, the mirror is gone from the list, and the package is installed.
# Covers: all three pass and the silent mirror was put first with the port
# asked for; an install that does not say it left the mirror fails; one that
# leaves the mirror in the list fails; a package dpkg does not know fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The listener stub stands in for python3 and stays up until the script stops it.
printf '#!/usr/bin/env bash\necho "$*" > "%s/listener-args"\nexec sleep 30\n' "$dir" > "$dir/bin/python3"
# dpkg -s: the package is installed unless STUB_NO_DPKG is set.
printf '#!/usr/bin/env bash\n[ -z "${STUB_NO_DPKG:-}" ]\n' > "$dir/bin/dpkg"
# apt-get update: records the list's first line as it was when the index was
# fetched, and fails when STUB_NO_INDEX is set.
printf '#!/usr/bin/env bash\nsed -n 1p "$LINUX_PACKAGES_MIRRORS" > "%s/index-first"\n[ -z "${STUB_NO_INDEX:-}" ]\n' "$dir" > "$dir/bin/apt-get"
# The install stub follows STUB_MODE: ok leaves the first mirror as apt_install.sh
# does; silent leaves it without saying so; keeps says so and leaves it in the list.
cat > "$dir/apt_install.sh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
first="$(sed -n 1p "$APT_MIRRORS" | awk '{print $1}')"
echo "$first" > "$APT_MIRRORS.first"
case "$STUB_MODE" in
  ok) echo "apt: leaving mirror $first"; rest="$(sed 1d "$APT_MIRRORS")"; printf '%s\n' "$rest" > "$APT_MIRRORS" ;;
  silent) rest="$(sed 1d "$APT_MIRRORS")"; printf '%s\n' "$rest" > "$APT_MIRRORS" ;;
  keeps) echo "apt: leaving mirror $first" ;;
esac
STUB
chmod +x "$dir"/bin/* "$dir/apt_install.sh"

# run <mode> [dpkg unknown: set to 1]: sets $status; output in $dir/out, $dir/err.
run() {
  printf 'http://archive.example/ubuntu/\tpriority:1\nhttp://mirror.example/ubuntu/\tpriority:2\n' > "$dir/mirrors.txt"
  status=0
  PATH="$dir/bin:$PATH" LINUX_PACKAGES_MIRRORS="$dir/mirrors.txt" LINUX_PACKAGES_PORT=8123 \
    LINUX_PACKAGES_PYTHON="$dir/bin/python3" LINUX_PACKAGES_APT_INSTALL="$dir/apt_install.sh" \
    LINUX_PACKAGES_AS_ROOT="" STUB_MODE="$1" STUB_NO_DPKG="${2:-}" \
    bash "$here/leave_silent_mirror.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

run ok
[ "$status" = 0 ] || fail "the silent mirror left exited $status: $(cat "$dir/err")"
[ "$(cat "$dir/mirrors.txt.first")" = "http://127.0.0.1:8123/ubuntu/" ] || fail "the silent mirror was not put first with the port asked for: $(cat "$dir/mirrors.txt.first")"
grep -F " 8123" "$dir/listener-args" > /dev/null || fail "the listener was not started on the port asked for: $(cat "$dir/listener-args")"
grep -F "silent mirror left, package installed" "$dir/out" > /dev/null || fail "no closing line: $(cat "$dir/out")"
ok "a left mirror and an installed package pass, with the silent mirror first on the port asked for"

run silent
[ "$status" = 1 ] || fail "an install that does not say it left the mirror exited $status, expected 1"
grep -F "::error::linux-packages: the silent mirror was not left" "$dir/err" > /dev/null || fail "the error does not say so: $(cat "$dir/err")"
ok "an install that does not say it left the mirror fails"

run keeps
[ "$status" = 1 ] || fail "a mirror kept in the list exited $status, expected 1"
grep -F "the silent mirror is still in the list" "$dir/err" > /dev/null || fail "the error does not say so: $(cat "$dir/err")"
ok "a mirror kept in the list fails"

run ok 1
[ "$status" = 1 ] || fail "a package dpkg does not know exited $status, expected 1"
grep -F "the package sl is not installed" "$dir/err" > /dev/null || fail "the error does not say so: $(cat "$dir/err")"
ok "a package that is not installed fails"

grep -F 127.0.0.1 "$dir/index-first" > /dev/null && fail "the index was fetched after the silent mirror was put in the list: $(cat "$dir/index-first")"
ok "the index is fetched before the silent mirror is put in the list"

STUB_NO_INDEX=1 run ok
[ "$status" = 1 ] || fail "an index that cannot be fetched exited $status, expected 1"
grep -F "the package index could not be fetched before the test" "$dir/err" > /dev/null || fail "no message: $(cat "$dir/err")"
ok "an index that cannot be fetched first fails with a message"

echo "leave_silent_mirror_test: all cases pass"
