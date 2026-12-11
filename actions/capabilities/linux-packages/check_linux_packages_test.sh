#!/usr/bin/env bash
# Proves check_linux_packages.sh offline, with stubs for dpkg, ninja and pkg-config.
#
# The check decides one thing: the two packages are installed and give what
# they should. Covers: all there passes; each package missing from dpkg fails
# and names it; ninja off the path fails; GTK unknown to pkg-config fails; a
# system other than Linux fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The check runs with only the stubs on its path, so a program it asks for
# that the case leaves out is missing, whatever the machine running the test
# has. Each case lists what the machine has: STUB_HAS_DPKG (the packages dpkg
# knows), and a stub per other program.
stubs="$dir/bin"
mkdir -p "$stubs"
cat > "$stubs/dpkg" <<'STUB'
#!/bin/bash
# dpkg -s <package>: known when it is in STUB_HAS_DPKG
for have in $STUB_HAS_DPKG; do
  if [ "$have" = "$2" ]; then exit 0; fi
done
exit 1
STUB
chmod +x "$stubs/dpkg"

# run <system> <packages dpkg knows> <programs that exist: ninja, pkg-config, gtk>
run() {
  rm -f "$stubs/ninja" "$stubs/pkg-config"
  case " $3 " in *" ninja "*) printf '#!/bin/bash\nexit 0\n' > "$stubs/ninja"; chmod +x "$stubs/ninja" ;; esac
  if [[ " $3 " == *" gtk "* ]]; then
    printf '#!/bin/bash\nexit 0\n' > "$stubs/pkg-config"
  else
    printf '#!/bin/bash\nexit 1\n' > "$stubs/pkg-config"
  fi
  chmod +x "$stubs/pkg-config"
  status=0
  PATH="$stubs" LINUX_PACKAGES_SYSTEM="$1" STUB_HAS_DPKG="$2" \
    "$BASH" "$here/check_linux_packages.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

run Linux "ninja-build libgtk-3-dev" "ninja gtk"
[ "$status" = 0 ] || fail "everything there exited $status: $(cat "$dir/err")"
grep -F "installed: libgtk-3-dev" "$dir/out" > /dev/null || fail "the packages are not listed: $(cat "$dir/out")"
ok "both packages, ninja and GTK pass"

run Linux "libgtk-3-dev" "ninja gtk"
[ "$status" = 1 ] || fail "no ninja-build exited $status, expected 1"
grep -F "::error::linux-packages: ninja-build is not installed" "$dir/err" > /dev/null || fail "the error does not name the package: $(cat "$dir/err")"
ok "a missing ninja-build fails, naming it"

run Linux "ninja-build" "ninja gtk"
[ "$status" = 1 ] || fail "no libgtk-3-dev exited $status, expected 1"
grep -F "::error::linux-packages: libgtk-3-dev is not installed" "$dir/err" > /dev/null || fail "the error does not name the package: $(cat "$dir/err")"
ok "a missing libgtk-3-dev fails, naming it"

run Linux "ninja-build libgtk-3-dev" "gtk"
[ "$status" = 1 ] || fail "no ninja program exited $status, expected 1"
grep -F "the ninja program is not on the path" "$dir/err" > /dev/null || fail "the error does not name ninja: $(cat "$dir/err")"
ok "ninja off the path fails"

run Linux "ninja-build libgtk-3-dev" "ninja"
[ "$status" = 1 ] || fail "no gtk+-3.0 exited $status, expected 1"
grep -F "pkg-config does not know gtk+-3.0" "$dir/err" > /dev/null || fail "the error does not name gtk+-3.0: $(cat "$dir/err")"
ok "GTK unknown to pkg-config fails"

run Darwin "ninja-build libgtk-3-dev" "ninja gtk"
[ "$status" = 1 ] || fail "macOS exited $status, expected 1"
grep -F "this system is Darwin" "$dir/err" > /dev/null || fail "the error does not name the system: $(cat "$dir/err")"
ok "another system fails"

echo "check_linux_packages_test: all cases pass"
