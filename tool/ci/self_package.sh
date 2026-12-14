#!/usr/bin/env bash
# Makes a job's work folder a small package that runs this repository's own code.
#
# A row of this repository's own support file runs the way a package's row
# does: through make-target, in a package. The package is the fixture
# actions/make-target/fixtures/row-package (its Makefile hands `check-%` to the
# repository's Makefile); this script copies it into the current folder and
# rewrites the checkout's internal refs to local paths (local_refs.sh), so the
# actions that run are the pull request's own and not those of main; and it
# deletes from the checkout the files its tool/unread.txt names.
#
# Usage: self_package.sh <checkout dir, relative to the current folder>
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: $0 <checkout dir>" >&2; exit 2; }
checkout="$1"
fixture="$checkout/actions/make-target/fixtures/row-package"
[ -d "$fixture" ] || { echo "::error::self-package: no fixture package in $checkout" >&2; exit 1; }

bash "$checkout/tool/ci/local_refs.sh" "$checkout" "$checkout"
mkdir -p tool
cp "$fixture/.fvmrc" "$fixture/pubspec.yaml" "$fixture/Makefile" .
cp "$fixture/tool/versions.env" tool/
# The row reads this checkout, so it loses the files the checkout's own
# tool/unread.txt names, as a consumer's row loses its unread files.
bash "$checkout/actions/setup/drop_unread.sh" "$checkout"
echo "self-package: the package of $fixture is in $(pwd)"
