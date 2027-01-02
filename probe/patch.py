"""Probe only: starts holders.sh in the guest once emulator.sh has returned.

Usage: python3 patch.py <ci checkout>
"""

import shutil
import sys
from pathlib import Path

ci = Path(sys.argv[1])
shutil.copy(Path(__file__).with_name("holders.sh"), ci / "tool/probe_holders.sh")
script = ci / "actions/capabilities/macos-vm/run_row_in_macos_vm.sh"
text = script.read_text(encoding="utf8")
old = 'bash "$CI_TOOL_ROOT/actions/capabilities/android-emulator/emulator.sh" run "$command" || code=$?\n'
if text.count(old) != 1:
    sys.exit(f"probe: the guest's script changed, {text.count(old)} matches")
new = old + '    echo "probe: $(date -u +%H:%M:%S) emulator.sh returned $code"\n    bash "$CI_TOOL_ROOT/tool/probe_holders.sh" "$$" &\n'
script.write_text(text.replace(old, new), encoding="utf8")
print("probe: patched")
