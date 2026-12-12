#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/tmp" "$dir/home"
cat > "$dir/fetch" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2"
printf '#!/usr/bin/env bash\nexit 0\n' > "$3"
chmod +x "$3"
STUB
cat > "$dir/bin/rustup" <<'STUB'
#!/usr/bin/env bash
echo "rustup $*"
STUB
cat > "$dir/bin/rustc" <<'STUB'
#!/usr/bin/env bash
echo "rustc 1.90.0"
STUB
printf '#!/usr/bin/env bash\necho "apt $*"\n' > "$dir/apt"
chmod +x "$dir/fetch" "$dir/bin/rustup" "$dir/bin/rustc" "$dir/apt"
env RUNNER_TEMP="$dir/tmp" HOME="$dir/home" RESULT_FILE="$dir/result" RUSTUP_FETCH="$dir/fetch" RUST_APT_INSTALL="$dir/apt" \
  PATH="$dir/bin:$PATH" bash "$here/guest_rust.sh" > "$dir/out"
grep -Fx "apt gcc libc6-dev" "$dir/out" >/dev/null
[ "$(grep -n "^apt" "$dir/out" | cut -d: -f1)" -lt "$(grep -n "^fetch" "$dir/out" | cut -d: -f1)" ]
grep -F "rustc 1.90.0" "$dir/out" >/dev/null
grep -F "path=$dir/home/.cargo/bin" "$dir/result" >/dev/null
echo "guest_rust_test: all cases pass"
