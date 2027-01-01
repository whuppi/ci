#!/usr/bin/env bash
# Checks the source a row fetches in its machine (the strangers' road): a repository
# of owner/name, a commit named by its forty hex digits, and a row that runs in a
# macOS virtual machine, since nothing of that tree may reach the runner. Both are
# empty on every other row, and then there is nothing to check.
#
# Env: ROW_SOURCE_REPOSITORY, ROW_SOURCE_COMMIT, ROW_SOURCE_FOLDER (the folder of the
# package the tree is fetched into, "." or one name), ROW_MACOS_VM (the row's machine).
set -euo pipefail

repository="${ROW_SOURCE_REPOSITORY:-}"
commit="${ROW_SOURCE_COMMIT:-}"
folder="${ROW_SOURCE_FOLDER:-.}"
[ -n "$repository$commit" ] || exit 0  # passes: a row that fetches nothing has nothing to check

refuse() { echo "::error::row: $1" >&2; exit 1; }
[[ "$repository" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9._-]+$ ]] || refuse "source-repository is not owner/name: '$repository'"
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || refuse "source-commit is not a commit of forty hex digits: '$commit'"
[[ "$folder" =~ ^(\.|[A-Za-z0-9][A-Za-z0-9._-]*)$ ]] || refuse "source-folder is '.' or one folder's name: '$folder'"
[ -n "${ROW_MACOS_VM:-}" ] || refuse "a row that fetches its source runs in a macOS virtual machine, and this one boots none: nothing of that source may reach the runner"
