#!/usr/bin/env bash
# The doc-samples tool: `doc_samples.sh <command> [args…]`, run from the package
# root, as `bash tool/ci_tool.sh tool/doc_samples/doc_samples.sh check`. The tool
# reads and writes paths relative to the folder it is run from. $DART names the
# Dart command and may be a word list (`fvm dart`); the default is `dart`. The
# tool imports only `dart:` libraries and its own files, so it needs no
# `pub get`. The exit code is the tool's.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

export DART="${DART:-dart}"
read -r -a dart_cmd <<< "$DART"
exec "${dart_cmd[@]}" "$here/bin/doc_samples.dart" "$@"
