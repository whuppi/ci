"""Probe only: puts lock.sh around the boot and in place of the walk's page step.

Usage: python3 patch.py <ci checkout>
"""

import shutil
import sys
from pathlib import Path

ci = Path(sys.argv[1])
folder = ci / "actions/capabilities/ios-simulator"


def change(path, old, new):
    text = path.read_text(encoding="utf8")
    if text.count(old) != 1:
        sys.exit(f"probe: {path.name} changed, {text.count(old)} matches of {old!r}")
    path.write_text(text.replace(old, new), encoding="utf8")


(ci / "tool/probe").mkdir(parents=True, exist_ok=True)
shutil.copy(Path(__file__).with_name("lock.sh"), ci / "tool/probe/probe_lock.sh")

change(
    folder / "boot_lib.sh",
    '  booted_udid="$2"\n  bootstatus_wait',
    '  booted_udid="$2"\n  bash "$here/../../../tool/probe/probe_lock.sh" before "$booted_udid"\n  bootstatus_wait',
)

walk = folder / "boot_runtimes.sh"
change(walk, ': "${IOS_SIMULATOR_VERSION_LIMIT:=1500}"', ': "${IOS_SIMULATOR_VERSION_LIMIT:=12000}"')
change(
    walk,
    '  IOS_SIMULATOR_UDID="$udid" bash "$page_script" || return 1\n}\n',
    """  local lock="$here/../../../tool/probe/probe_lock.sh" opened=0
  bash "$lock" ladder "$v" "$udid" || opened=$?
  bash "$lock" record "$v" "$udid"
  bash "$lock" keys "$v"
  if [ "${PROBE_VARIANT:-asis}" = asis ]; then
    # 18.1 is installed, never booted, so that its binaries can be set beside 18.0's
    local other
    other="$(line_of 18.1)"
    other="${other#*$'\\t'}"
    DEVELOPER_DIR="$(select_xcode 18.1 18.1)" INPUTS_RUNTIME=18.1 INPUTS_MODEL="${other%%$'\\t'*}" \\
      RESULT_FILE="$work/result-probe" RUNNER_TEMP="$work" GITHUB_ENV='' bash "$install_script" &&
      bash "$lock" keys 18.1
  fi
  return "$opened"
}
""",
)
print("probe: patched")
