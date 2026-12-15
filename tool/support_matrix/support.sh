#!/usr/bin/env bash
# The support tool: `support.sh <command> [args…]`, run from the package root, as
# `bash tool/ci_tool.sh tool/support_matrix/support.sh check`. The tool reads and
# writes paths relative to the folder it is run from, so it runs there; its own
# folder only holds the Dart package. $DART names the Dart command and may be a
# word list (`fvm dart`); the default is `dart`. The folder is fetched with
# `pub get` only when its package config is missing. The exit code is the tool's.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

read -r -a dart_cmd <<< "${DART:-dart}"
if [ ! -f "$here/.dart_tool/package_config.json" ]; then
  (cd "$here" && "${dart_cmd[@]}" pub get > /dev/null)
fi
exec "${dart_cmd[@]}" run "$here/bin/support_matrix.dart" "$@"
