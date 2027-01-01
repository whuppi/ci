#!/usr/bin/env bash
# Tests: prepare_host.sh clear_disk.sh mount_volume.sh
# Proves what the capability does to the host offline: the scripts run in a copy of their
# tree whose package script is a stub, and sudo is a stub that only writes down its words.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" > /dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

scripts="$dir/ci/actions/capabilities/macos-vm"
mkdir -p "$scripts" "$dir/ci/tool/ci" "$dir/bin"
cp "$here/prepare_host.sh" "$here/clear_disk.sh" "$here/mount_volume.sh" "$scripts/"
printf '#!/usr/bin/env bash\necho "apt $*" >> "$CALLS"\n' > "$dir/ci/tool/ci/apt_install.sh"
cat > "$dir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
echo "sudo $*" >> "$CALLS"
if [ "$1" = tee ]; then cat > /dev/null; fi
STUB
printf '#!/usr/bin/env bash\necho Avail\necho "${FREE:-0}"\n' > "$dir/bin/df"
printf '#!/usr/bin/env bash\n[ -n "${MOUNTED:-}" ]\n' > "$dir/bin/mountpoint"
chmod +x "$dir"/bin/*
: > "$dir/kvm"
echo "flags : fpu avx avx2 bmi1" > "$dir/cpuinfo"
echo "flags : fpu avx bmi1" > "$dir/old-cpuinfo"

# run <expected exit> <script> [VAR=value...] -- [arguments]
run() {
  local want="$1" script="$2" got=0 vars=()
  shift 2
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  : > "$dir/calls"
  env -u RUNNER_ENVIRONMENT -u RUNNER_OS PATH="$dir/bin:$PATH" CALLS="$dir/calls" MACOS_VM_KVM="$dir/kvm" MACOS_VM_CPUINFO="$dir/cpuinfo" \
    ${vars[@]+"${vars[@]}"} bash "$scripts/$script" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "$script: exit $got, expected $want"; }
}

run 0 prepare_host.sh -- dmg2img
has "$dir/calls" "sudo tee /sys/module/kvm/parameters/ignore_msrs"
has "$dir/calls" "qemu-system-x86"
has "$dir/calls" "dmg2img"
ok "a host with KVM gets the switch, qemu and the packages asked for"
run 1 prepare_host.sh MACOS_VM_KVM="$dir/no-device" --
has "$dir/out" "gives no KVM"
hasnt "$dir/calls" "apt "
ok "a host with no KVM is refused before anything is installed"
run 0 prepare_host.sh INPUTS_ARCH=arm64 --
has "$dir/calls" "sshpass"
hasnt "$dir/calls" "qemu-system-x86"
hasnt "$dir/calls" "ignore_msrs"
ok "the arm64 machine gets its tools, and neither Ubuntu's qemu nor the switch of KVM"
run 1 prepare_host.sh INPUTS_ARCH=arm64 MACOS_VM_KVM="$dir/no-device" --
has "$dir/out" "gives no KVM"
run 1 prepare_host.sh INPUTS_ARCH=arm64 MACOS_VM_CPUINFO="$dir/old-cpuinfo" --
has "$dir/out" "no AVX2"
hasnt "$dir/calls" "apt "
run 0 prepare_host.sh MACOS_VM_CPUINFO="$dir/old-cpuinfo" --
ok "an arm64 machine is refused before anything is installed when KVM or AVX2 is missing"

run 1 clear_disk.sh --
has "$dir/out" "runs on a GitHub-hosted Linux runner only"
[ ! -s "$dir/calls" ] || fail "something was removed from a machine that is not hosted"
run 1 clear_disk.sh RUNNER_ENVIRONMENT=self-hosted RUNNER_OS=Linux --
[ ! -s "$dir/calls" ] || fail "something was removed from a person's own Linux machine"
run 1 clear_disk.sh RUNNER_ENVIRONMENT=github-hosted RUNNER_OS=macOS --
[ ! -s "$dir/calls" ] || fail "something was removed from a Mac"
ok "nothing is removed from a machine that is no hosted Linux runner"
run 0 clear_disk.sh RUNNER_ENVIRONMENT=github-hosted RUNNER_OS=Linux --
has "$dir/calls" " /opt/hostedtoolcache /usr/share/swift"
run 0 clear_disk.sh RUNNER_ENVIRONMENT=github-hosted RUNNER_OS=Linux INPUTS_ARCH=arm64 --
has "$dir/calls" " /opt/hostedtoolcache/CodeQL /usr/share/swift"
has "$dir/calls" "/usr/local/lib/android"
run 0 clear_disk.sh RUNNER_ENVIRONMENT=github-hosted RUNNER_OS=Linux MACOS_VM_ANDROID=true --
hasnt "$dir/calls" "/usr/local/lib/android"
has "$dir/calls" "sudo rm -rf /usr/share/dotnet /opt/ghc"
run 0 clear_disk.sh RUNNER_ENVIRONMENT=github-hosted RUNNER_OS=Linux MACOS_VM_ANDROID=guest --
hasnt "$dir/calls" "/usr/local/lib/android"
ok "a hosted runner is cleared, and keeps its tools for arm64 and its Android SDK for a phone"

run 0 mount_volume.sh FREE=121000000000 -- "$dir/volume" 15
has "$dir/calls" "sudo truncate -s 106000000000 /macos-vm-"
has "$dir/calls" "compress-force=zstd:1"
has "$dir/calls" "$dir/volume"
ok "the volume may grow to what is free, less the part kept"
run 1 mount_volume.sh FREE=50000000000 -- "$dir/volume" 15
has "$dir/out" "too little for a macOS disk"
hasnt "$dir/calls" "mkfs"
ok "a disk that is too small is refused"
run 0 mount_volume.sh MOUNTED=1 -- "$dir/volume" 15
[ ! -s "$dir/calls" ] || fail "a mounted volume was made again"
ok "a volume that is mounted is left alone"
echo "prepare_host_test: all cases pass"
