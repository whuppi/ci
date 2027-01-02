"""Probe only: puts slow.sh between the emulator's launch and its settling.

Usage: python3 patch.py <ci checkout> <multiplier, 0 for none>
"""

import sys
from pathlib import Path

ci, mult = Path(sys.argv[1]), sys.argv[2]
if mult not in ("0", "10"):
    sys.exit(f"probe: a multiplier of 0 or 10, not {mult!r}")
folder = ci / "actions/capabilities/android-emulator"


def change(path, old, new):
    text = path.read_text(encoding="utf8")
    if text.count(old) != 1:
        sys.exit(f"probe: {path.name} changed, {text.count(old)} matches of {old!r}")
    path.write_text(text.replace(old, new), encoding="utf8")


hook = (Path(__file__).with_name("slow.sh")).read_text(encoding="utf8").replace("__MULT__", mult)
(folder / "probe_slow.sh").write_text(hook, encoding="utf8")

script = folder / "emulator.sh"
change(
    script,
    'if [ -n "${SNAP_FLAG:-}" ]; then launch "$SNAP_FLAG"; else launch; fi\n',
    'if [ -n "${SNAP_FLAG:-}" ]; then launch "$SNAP_FLAG"; else launch; fi\n'
    '    source "$here/probe_slow.sh"\n    probe_slow\n',
)
# what the phone says, when it is given up on and when the command has run
change(script, '  why_not_settled\n  adb_log_report\n  stop\n', '  why_not_settled\n  probe_report\n  adb_log_report\n  stop\n')
change(script, '    if [ "$status" != 0 ]; then adb_log_report; fi\n    stop\n',
       '    if [ "$status" != 0 ]; then adb_log_report; fi\n    probe_report\n    stop\n')
print(f"probe: patched, multiplier {mult}")
