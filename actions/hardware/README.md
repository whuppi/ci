# hardware

The first thing a row learns about its runner, before anything is installed.

- **One line of the log** (`machine.sh`): the processors, the processor's name, its maker and its x86-64 level, the memory and the load. Each is read from what the kernel reports (`/proc/cpuinfo` and `/proc/meminfo`, `sysctl` on a Mac). A part that cannot be read is a question mark or is left out, and never fails a row. A Mac reports no x86-64 level.
- **A host can run the machine it boots** (`judge_hardware.sh`): on a Linux runner that boots a virtual Mac, the processor has what the machine's `musts` of `places.json` name, such as `has=avx2` for an arm64 one. A difference is red before anything is fetched.
- **A Mac is the system its row claims** (`check_label.sh`): the macOS, the Xcode and the processor of the row's `label`, from `tool/support_matrix/data/places.json`. A difference is red.

## A package with steps of its own

Nothing to do. `actions/row-setup` calls this action after it has read the row, so a caller of `row-setup` and `row-run` has the line and the check.
