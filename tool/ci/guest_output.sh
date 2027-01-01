#!/usr/bin/env bash
# Runs a command whose output comes from a virtual machine, between GitHub's
# ::stop-commands:: and its end, so that a line the guest writes, which is the
# package's code, is never read as a workflow command. The end word is random and
# never handed to the guest. It is printed when the command ends and when this
# script is ended.
#
# Usage: guest_output.sh <command> [<argument>...]
set -uo pipefail

[ $# -gt 0 ] || { echo "usage: guest_output.sh <command> [<argument>...]" >&2; exit 2; }
token="ci-$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
# The end is set before the stop is printed, so a script ended between them leaves no
# stop open. A blank line first: the guest's last line may end without a new line.
trap 'printf "\n::%s::\n" "$token"' EXIT
printf '::stop-commands::%s\n' "$token"
"$@" 2>&1
