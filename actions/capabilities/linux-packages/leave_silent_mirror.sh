#!/usr/bin/env bash
# Proves on a real runner that the package install leaves a first mirror that never answers.
#
# The runner side of the linux-packages capability: tool/ci/apt_install.sh run
# against the runner's own apt and mirror list, which its offline test stubs.
# The script puts a mirror at the head of the list that accepts a connection
# and never answers, installs one small package through apt_install.sh with a
# short index limit, and fails unless the install said it left that mirror,
# the mirror is gone from the list and the package is installed. It rewrites
# the machine's mirror list as root, so a developer runs it only on a machine
# they can throw away; a CI row runs it through `make check-silent-mirror`, after the capability.
#
# Env: none. Needs Linux with apt, python3 and sudo.
#
# Overrides for the offline test (leave_silent_mirror_test.sh); each default is
# what a runner uses, so nothing changes when they are unset:
#   LINUX_PACKAGES_MIRRORS      the mirror list (default /etc/apt/apt-mirrors.txt)
#   LINUX_PACKAGES_PORT         the port the silent mirror holds (default 8099)
#   LINUX_PACKAGES_PYTHON       the program that holds the port (default python3)
#   LINUX_PACKAGES_APT_INSTALL  the install script (default tool/ci/apt_install.sh)
#   LINUX_PACKAGES_APT_GET      the program that fetches the index first (default apt-get)
#   LINUX_PACKAGES_AS_ROOT      the command that runs a write as root; set and
#                               empty runs it as the caller (default sudo)
#
# Usage: leave_silent_mirror.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"

mirrors="${LINUX_PACKAGES_MIRRORS:-/etc/apt/apt-mirrors.txt}"
port="${LINUX_PACKAGES_PORT:-8099}"
python="${LINUX_PACKAGES_PYTHON:-python3}"
apt_install="${LINUX_PACKAGES_APT_INSTALL:-$CI_ROOT/tool/ci/apt_install.sh}"
as_root="$(as_root LINUX_PACKAGES)"
silent="http://127.0.0.1:$port/ubuntu/"

die() {
  echo "::error::linux-packages: $*" >&2
  exit 1
}

[ -f "$mirrors" ] || die "no mirror list at $mirrors"
log="$(mktemp)"
listener=""
cleanup() {
  if [ -n "$listener" ]; then kill "$listener" 2> /dev/null || true; fi
  rm -f "$log"
}
trap cleanup EXIT

echo "the runner's list:"
cat "$mirrors"
# The install below gives an index five seconds, so that the silent mirror is
# left quickly. A real mirror answers in that time only when the index is
# already fresh, so it is fetched once here, with no limit of ours.
$as_root "${LINUX_PACKAGES_APT_GET:-apt-get}" update || die "the package index could not be fetched before the test"
# A port that accepts a connection and never answers.
"$python" -c 'import socket, sys, time; s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(64); time.sleep(600)' "$port" &
listener=$!
rest="$(cat "$mirrors")"
printf '%s\tpriority:0\n%s\n' "$silent" "$rest" | $as_root tee "$mirrors" > /dev/null
APT_UPDATE_LIMIT=5 APT_MIRRORS="$mirrors" bash "$apt_install" sl | tee "$log"

grep -F "apt: leaving mirror $silent" "$log" > /dev/null || die "the silent mirror was not left"
if grep -F 127.0.0.1 "$mirrors" > /dev/null; then die "the silent mirror is still in the list"; fi
dpkg -s sl > /dev/null || die "the package sl is not installed"
echo "silent mirror left, package installed"
