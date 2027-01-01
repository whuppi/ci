#!/usr/bin/env bash
# Takes the test-results archive a virtual machine hands back, read through before
# anything is written: regular files and folders alone, no link, no path that leaves
# the folder, within a size limit. The archive comes from the guest, which runs the
# package's code, so it is judged as that code's.
#
# It is unpacked into a new folder of the runner's temporary space first, then placed
# under <workspace>/test-results, where the row's reports are judged and uploaded
# from. A link on the way there (test-results itself, a folder or a file under it)
# refuses the whole archive: nothing is written through a link.
#
# Usage: take_results.sh <workspace>      the archive (tar) on stdin
: "${CI_RESULTS_BYTES_LIMIT:=536870912}"   # bytes the results of one row may weigh
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
workspace="${1:?usage: take_results.sh <workspace>}"
new="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/results-XXXXXX")"
trap 'rm -rf "$new"' EXIT

# One byte over the limit is enough to see that the archive is too big, and a stream
# that never ends cannot fill the disk.
head -c "$((CI_RESULTS_BYTES_LIMIT + 1))" > "$new/archive.tar"
CI_RESULTS_BYTES_LIMIT="$CI_RESULTS_BYTES_LIMIT" python3 -I "$here/take_results.py" "$new/archive.tar" "$new/tree" "$workspace"
