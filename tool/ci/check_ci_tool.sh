#!/usr/bin/env bash
# Fails a package whose tool/ci_tool.sh is not the copy at the release it pins.
#
# tool/ci_tool.sh is the one file of whuppi/ci's tools that a package commits:
# it fetches the tools of the release the package's workflows pin and runs them
# from there. So it must be the copy of that release, and a move of the pin
# moves it too. This compares the file with the one in the checkout of whuppi/ci
# that pr-checks makes at .whuppi-ci, which is the pinned release.
#
# Env: CI_CHECKOUT  the checkout of whuppi/ci (default .whuppi-ci)
# A missing or differing copy fails with the command that copies it from the tag.
#
# Usage: bash .whuppi-ci/tool/ci/check_ci_tool.sh   (from a package's root)
set -euo pipefail

ci_dir="${CI_CHECKOUT:-.whuppi-ci}"
src="$ci_dir/tool/ci_tool.sh"
dst="tool/ci_tool.sh"
[ -f "$src" ] || { echo "$src is missing: the checkout is not whuppi/ci at its pinned release" >&2; exit 1; }
if [ ! -f "$dst" ]; then
  echo "::error file=$dst::$dst is missing. Copy it from the release this package pins: cp $src $dst (the 11.0.0 migration in whuppi/ci's CHANGELOG)"
  exit 1
fi
if ! cmp -s "$src" "$dst"; then
  echo "::error file=$dst::$dst differs from whuppi/ci at the pinned release. Copy it from the tag: cp $src $dst"
  exit 1
fi
echo "✓ tool/ci_tool.sh matches whuppi/ci at the pinned release"
