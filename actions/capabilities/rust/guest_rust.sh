#!/usr/bin/env bash
# Installs the caller's pinned Rust toolchain inside linux-vm. Cargo caches are
# deliberately absent: the machine row is the from-nothing build.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
root="$(ci_root)"
source "$root/tool/versions.env"
source "$PWD/tool/versions.env"

if [ "${ROW_RUST_CACHE:-}" != "" ] && [ "${ROW_RUST_CACHE:-}" != false ]; then
  echo "linux-vm: rust-cache key ignored; a row in the machine builds from nothing"
fi

tmp="${RUNNER_TEMP:?}/rustup-init"
mkdir -p "$tmp"
url="https://static.rust-lang.org/rustup/archive/$RUSTUP_INIT_VERSION/x86_64-unknown-linux-gnu/rustup-init"
fetch="${RUSTUP_FETCH:-$root/tool/fetch_verified.sh}"
# rustc links through the system's C compiler (`cc`), which the machine's base
# set lacks: gcc and the C library's headers come first.
bash "${RUST_APT_INSTALL:-$root/tool/ci/apt_install.sh}" gcc libc6-dev
bash "$fetch" "$url" "$RUSTUP_INIT_SHA256_LINUX_X64" "$tmp/rustup-init"
chmod +x "$tmp/rustup-init"
"$tmp/rustup-init" -y --default-toolchain none --profile minimal --no-modify-path
export PATH="$HOME/.cargo/bin:$PATH"
rustup toolchain install "$RUST_VERSION" --profile minimal --no-self-update
rustup default "$RUST_VERSION"
rustc --version
write_result path "$HOME/.cargo/bin"
