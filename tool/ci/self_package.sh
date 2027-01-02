#!/usr/bin/env bash
# Makes a job's work folder a small package that runs this repository's own code.
#
# A row of this repository's own support file runs the way a package's row
# does: through row, in a package. The package is the fixture
# actions/row/fixtures/row-package (its Makefile hands `check-%` to the
# repository's Makefile); this script copies it into the current folder and
# rewrites the checkout's internal refs to local paths (local_refs.sh), so the
# actions that run are the pull request's own and not those of main; and it
# deletes from the checkout the files its tool/unread.txt names.
#
# Usage: self_package.sh <checkout dir, relative to the current folder>
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: $0 <checkout dir>" >&2; exit 2; }
checkout="$1"
fixture="$checkout/actions/row/fixtures/row-package"
[ -d "$fixture" ] || { echo "::error::self-package: no fixture package in $checkout" >&2; exit 1; }

bash "$checkout/tool/ci/local_refs.sh" "$checkout" "$checkout"
mkdir -p tool
cp "$fixture/.fvmrc" "$fixture/pubspec.yaml" "$fixture/Makefile" .
cp "$fixture/tool/versions.env" tool/
# The wrapper is this repository's own file, copied at run time as a package commits it from its tag.
cp "$checkout/tool/ci_tool.sh" tool/
cp -R "$fixture/vendor" .
# The rust capability reads the revision of the vendored crate from git, so the
# package is a repository with one commit of its own files, as a repository's is.
# The crate's Cargo.lock is ignored by the *.lock rule, so it is added with -f.
git init -q .
git add -f Makefile tool vendor
git -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m fixture
# The row reads this checkout, so it loses the files the checkout's own
# tool/unread.txt names, as a repository's row loses its unread files.
bash "$checkout/actions/row-setup/drop_unread.sh" "$checkout"
# The package's make runs the checks inside the checkout, and they write test-results/ where
# they run, while a row collects the folder of the package: one folder under both names, so
# that a row ended at its limit brings back what the checks had written by then. Git for
# Windows copies in place of a link, and there the two stay apart.
mkdir -p test-results
ln -s ../test-results "$checkout/test-results"
# .gitignore's `/test-results/` names a folder, and a link is none.
if [ -e "$checkout/.git" ]; then
  exclude="$(git -C "$checkout" rev-parse --git-path info/exclude)"
  case "$exclude" in /*) ;; *) exclude="$checkout/$exclude" ;; esac
  mkdir -p "$(dirname "$exclude")"
  echo /test-results >> "$exclude"
fi
echo "self-package: the package of $fixture is in $(pwd)"
