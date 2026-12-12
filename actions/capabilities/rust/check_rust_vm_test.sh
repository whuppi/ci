#!/usr/bin/env bash
# Tests: check_rust_vm.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"
cat > "$dir/bin/cargo" <<'STUB'
#!/usr/bin/env bash
echo rust hello from the machine
STUB
chmod +x "$dir/bin/cargo"
PATH="$dir/bin:$PATH" bash "$here/check_rust_vm.sh" > "$dir/out"
grep -Fx 'rust hello from the machine' "$dir/out" >/dev/null
echo "check_rust_vm_test: all cases pass"
