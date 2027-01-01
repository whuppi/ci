#!/usr/bin/env bash
# Answers the one PlistBuddy call that our scripts make, reading the file with python3.
#
# check_ios_simulator.sh of ios-simulator reads Safari's version with PlistBuddy, which
# only a Mac has; it takes the reader from IOS_SIMULATOR_PLISTBUDDY, which boot_x86sim.sh
# sets to this. It answers `-c "Print :<Key>" <file>` for a top-level key that holds a
# single value, and refuses any other call with exit 64 and a line naming it. A key the
# file lacks, a key that holds a list or a dictionary and a file that is no property list
# are errors, as they are with PlistBuddy.
#
# Usage: plistbuddy_stub.sh -c "Print :<Key>" <file>
set -euo pipefail

refuse() {
  echo "PlistBuddy (x86sim): no such call here: $*" >&2
  exit 64
}

[ $# = 3 ] && [ "$1" = -c ] || refuse "$@"
command="$2"
case "$command" in
  "Print :"*) key="${command#Print :}" ;;
  *) refuse "$@" ;;
esac
case "$key" in "" | *:* | *" "*) refuse "$@" ;; esac

python3 -I - "$key" "$3" <<'EOF'
import plistlib, sys

key, path = sys.argv[1:3]
try:
    with open(path, "rb") as source:
        values = plistlib.load(source)
except Exception as error:
    sys.exit("PlistBuddy (x86sim): %s could not be read: %s" % (path, error))
if not isinstance(values, dict) or key not in values:
    sys.exit('Print: Entry, ":%s", Does Not Exist' % key)
value = values[key]
if isinstance(value, bool):
    value = "true" if value else "false"
elif not isinstance(value, (str, int, float)):
    sys.exit("PlistBuddy (x86sim): :%s holds no single value" % key)
print(value)
EOF
