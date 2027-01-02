# hardware

The first thing a row learns about its runner, before anything is installed.

- **One line of the log** (`machine.sh`): the processors, the processor's name, its maker and its x86-64 level, the memory and the load. Each is read from what the kernel reports (`/proc/cpuinfo` and `/proc/meminfo`, `sysctl` on a Mac). A part that cannot be read is a question mark or is left out, and never fails a row. A Mac reports no x86-64 level.
- **A host can run the machine it boots** (`judge_hardware.sh`): on a Linux runner that boots a virtual Mac, the processor has what the machine's `musts` of `places.json` name, such as `has=avx2` for an arm64 one. A difference is red before anything is fetched.
- **A drawn row gives its runner back** (`judge_hardware.sh`): on a draw before the last, a processor that does not meet the machine's `musts`, the row's `hardware` or, on the first draw, its wish, ends the row here with `gave-back=true`, and the next draw takes it.
- **A Mac is the system its row claims** (`check_label.sh`): the macOS, the Xcode and the processor of the row's `label`, from `tool/support_matrix/data/places.json`. A difference is red.

## A package with steps of its own

Nothing to do for the line and the checks: `actions/row-setup` calls this action after it has read the row. A drawn row needs `actions/row` in a step of id `row`: the support tool refuses a `row_steps` file without one.
