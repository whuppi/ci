#!/usr/bin/env bash
# Prints which addresses and ports the virtual machine's user tried and was refused
# (the LOG rules of close_host.sh), each with its count, most first. It reads the
# kernel's log, which holds no word of the guest. A log that cannot be read is said;
# it never fails the caller, whose own result stands.
#
# Usage: refused_ports.sh <label>    (the caller's name in front of each line)
set -uo pipefail

label="${1:?usage: refused_ports.sh <label>}"
if ! log="$(sudo -n dmesg 2>/dev/null)"; then
  echo "$label: the kernel's log cannot be read, so what was refused is unknown"
  exit 0  # passes: a report, never a verdict
fi
found="$(grep 'ci-refused: ' <<< "$log" | sed -n 's/.* DST=\([^ ]*\) .* PROTO=\([^ ]*\) .*DPT=\([0-9]*\).*/\1:\3 \2/p' | sort | uniq -c | sort -rn)"
[ -n "$found" ] || exit 0  # passes: nothing was refused
echo "$label: refused to the machine's user (count, address:port, protocol):"
sed -n '1,40p' <<< "$found" | sed "s/^ */$label:   /"
more=$(($(grep -c . <<< "$found") - 40))
[ "$more" -le 0 ] || echo "$label:   and $more more addresses, each tried no more often than the last above"
