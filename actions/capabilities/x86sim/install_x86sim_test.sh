#!/usr/bin/env bash
# Tests: install_x86sim.sh x86sim_limits.sh
# Proves install_x86sim.sh offline: stubs stand for the download, the disk clearing, sysctl
# and oras, and the "release" is a script that unpacks a stub x86sim. Cases: the translator is
# fetched before the first x86sim command, and one that cannot be stops before it; the pinned file
# is asked for by its digest and unpacked, the command is written and the load limit
# switched off; a download that fails, a release that does not unpack or hangs, a sysctl
# that fails and a limit that cannot be set each fail with their own line.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
source "$root/tool/versions.env"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

cat > "$dir/bin/fetch" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$CALLS"
[ -z "${FETCH_FAILS:-}" ] || exit 1
cat > "$3" <<'APPIMAGE'
#!/usr/bin/env bash
[ "$1" = --appimage-extract ] || exit 1
[ -z "${EXTRACT_HANGS:-}" ] || sleep 20
[ -z "${EXTRACT_FAILS:-}" ] || exit 1
mkdir -p squashfs-root
cat > squashfs-root/AppRun <<'RUN'
#!/usr/bin/env bash
echo "AppRun $*" >> "$CALLS"
[ -z "${LIMITS_FAIL:-}" ] || exit 1
RUN
chmod +x squashfs-root/AppRun
APPIMAGE
STUB
cat > "$dir/bin/clear" <<'STUB'
#!/usr/bin/env bash
echo "clear $*" >> "$CALLS"
STUB
cat > "$dir/bin/sysctl" <<'STUB'
#!/usr/bin/env bash
echo "sysctl $*" >> "$CALLS"
[ -z "${SYSCTL_FAILS:-}" ] || exit 1
STUB
cat > "$dir/bin/oras" <<'STUB'
#!/usr/bin/env bash
echo "oras $1 $2" >> "$CALLS"
exit 1
STUB
chmod +x "$dir/bin/"*
# the pins of a row: none for the translator, whatever the repository's own file says
printf 'X86SIM_VERSION="%s"\nX86SIM_TRANSLATOR=""\n' "$X86SIM_VERSION" > "$dir/pins"

# run <expected exit> [VAR=value...]
run() {
  local want="$1" status=0
  shift
  : > "$dir/calls"
  rm -rf "${dir:?}/work"
  mkdir -p "$dir/work"
  env CALLS="$dir/calls" PATH="$dir/bin:$PATH" X86SIM_TMP="$dir/work" X86SIM_FETCH="$dir/bin/fetch" \
    X86SIM_CLEAR="$dir/bin/clear" X86SIM_AS_ROOT= X86SIM_PINS="$dir/pins" X86SIM_ORAS="$dir/bin/oras" ${@+"$@"} bash "$here/install_x86sim.sh" > "$dir/out" 2>&1 || status=$?
  [ "$status" = "$want" ] || { cat "$dir/out" >&2; fail "exit $status, expected $want for $*"; }
}

run 0
has "$dir/calls" "clear --keep-tools"
has "$dir/calls" "fetch https://github.com/x86sim/x86sim/releases/download/v$X86SIM_VERSION/x86sim-$X86SIM_VERSION-x86_64.AppImage $X86SIM_SHA256_LINUX_X64"
has "$dir/calls" "sysctl -q -w kernel.apparmor_restrict_unprivileged_userns=0"
has "$dir/calls" "AppRun x86sim limits set X86SIM_MAX_LOAD=0"
[ -x "$dir/work/x86sim/bin/x86sim" ] || fail "no x86sim command was written"
[ ! -e "$dir/work/x86sim/x86sim.AppImage" ] || fail "the AppImage was not removed"
ok "the pinned release is fetched by its digest, unpacked, and the host readied"

run 1 FETCH_FAILS=1
has "$dir/out" "::error::x86sim: the release could not be fetched by its digest"
run 1 EXTRACT_FAILS=1
has "$dir/out" "::error::x86sim: the release did not unpack"
run 1 EXTRACT_HANGS=1 X86SIM_INSTALL_LIMIT=1
has "$dir/out" "did not end in 1 seconds"
ok "a release that cannot be fetched, does not unpack or hangs fails"

printf 'X86SIM_VERSION="%s"\nX86SIM_TRANSLATOR="ghcr.io/o/r@sha256:%064d"\n' "$X86SIM_VERSION" 0 > "$dir/pinned"
run 1 X86SIM_PINS="$dir/pinned"
has "$dir/calls" "oras manifest fetch"
if grep -F AppRun "$dir/calls" > /dev/null; then fail "x86sim ran before its translator was in"; fi
ok "the translator goes in before the first x86sim command, and a fetch that fails stops there"

run 1 SYSCTL_FAILS=1
has "$dir/out" "::error::x86sim: unprivileged user namespaces could not be allowed"
run 1 LIMITS_FAIL=1
has "$dir/out" "::error::x86sim: x86Sim's load limit could not be switched off"
ok "a host that cannot be readied fails"
echo "install_x86sim_test: all cases pass"
