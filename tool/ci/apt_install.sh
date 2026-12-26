#!/usr/bin/env bash
# Installs Ubuntu packages on a CI runner without waiting on a slow mirror.
#
# A hosted runner's first apt mirror sometimes answers at a crawl. apt has no
# minimum speed, so it stays on that mirror for the whole download and the job
# runs into its limit (actions/runner-images#14823). This script gives the
# index and the download a time limit each. When one runs out, it removes the
# mirror apt tries first from the runner's mirror list and tries again; files
# already downloaded are kept. The install itself runs with no download, so
# dpkg never waits on a mirror.
#
# A source that is not Ubuntu's can fail by itself (a vendor's repository that
# answers 403): the index step then fails as a whole, and the install goes on,
# since only the download can say whether a package needed that source.
#
# Run by the capabilities that install an Ubuntu package (linux-packages,
# headless-display, debug-ssh); tool/ci/apt_install_test.sh proves it offline.
#
# The limits are declared in the block below and can be changed for a test;
# APT_MIRRORS names the mirror list's path.
#
# Usage: tool/ci/apt_install.sh <package>...
: "${APT_UPDATE_LIMIT:=90}"     # seconds the package index update may take
: "${APT_DOWNLOAD_LIMIT:=120}"  # seconds the package download may take
: "${APT_LOCK_LIMIT:=60}"       # seconds dpkg waits for another process to release its lock
set -euo pipefail
# shellcheck source=wait_lib.sh
source "${BASH_SOURCE[0]%/*}/wait_lib.sh"

[ $# -gt 0 ] || { echo "usage: $0 <package>..." >&2; exit 2; }

mirrors="${APT_MIRRORS:-/etc/apt/apt-mirrors.txt}"
lock=(-o "DPkg::Lock::Timeout=$APT_LOCK_LIMIT")

# Removes the line with the lowest "priority:N" (the first line when no line
# has one). Returns 1 when the list is missing or has one mirror left.
drop_first_mirror() {
  [ -f "$mirrors" ] || return 1
  [ "$(grep -c . "$mirrors")" -gt 1 ] || return 1
  local line
  line="$(awk '
    NF { p = 0; found = 0
         for (i = 2; i <= NF; i++) if ($i ~ /^priority:[0-9]+$/) { split($i, a, ":"); p = a[2]; found = 1 }
         if (!found) p = NR * 1000000
         if (best == "" || p < bestp) { best = NR; bestp = p } }
    END { print best }' "$mirrors")"
  echo "apt: leaving mirror $(sed -n "${line}p" "$mirrors" | awk '{print $1}')"
  local rest
  rest="$(sed "${line}d" "$mirrors")"
  printf '%s\n' "$rest" | sudo tee "$mirrors" >/dev/null
}

for attempt in 1 2 3; do
  # apt-get update fails as a whole when one source fails, and a hosted runner
  # carries sources of other vendors that the packages asked for do not come
  # from. So a failed index is not the end of the attempt: the download decides,
  # and it fails by itself when a source it needs has no index. An index that
  # ran past its limit is the slow mirror, and ends the attempt as before.
  index=0
  bounded "$APT_UPDATE_LIMIT" sudo apt-get "${lock[@]}" update || index=$?
  if [ "$index" != 0 ] && [ "$index" != 124 ] && [ "$index" != 137 ]; then
    echo "apt: the index of a source failed (exit $index); going on, the packages may not come from it"
    index=0
  fi
  if [ "$index" = 0 ] &&
     bounded "$APT_DOWNLOAD_LIMIT" sudo apt-get "${lock[@]}" install -y --download-only "$@"; then
    sudo apt-get "${lock[@]}" install -y --no-download "$@"
    exit 0  # passes: the download and the install both succeeded
  fi
  echo "apt: attempt $attempt failed or ran past its limit (index ${APT_UPDATE_LIMIT}s, download ${APT_DOWNLOAD_LIMIT}s)"
  drop_first_mirror || echo "apt: no other mirror to move to; trying the same one again"
done

echo "apt: could not fetch $* in three attempts" >&2
exit 1
