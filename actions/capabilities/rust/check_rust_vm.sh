#!/usr/bin/env bash
# Builds and runs the hello crate used by the Linux VM Rust row.
set -euo pipefail
fixture="$(cd "$(dirname "$0")/../../../tool/ci/fixtures/rust-hello" && pwd)"
cargo run --manifest-path "$fixture/Cargo.toml" | grep -Fx 'rust hello from the machine'
echo "rust: guest cargo run printed the expected hello"
