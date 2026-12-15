#!/usr/bin/env bash
# Installs the whuppi/ci git hooks into this clone's own hooks folder: a
# commit-msg hook (check_commit_msg.sh) and a pre-commit hook (check_tracked.sh
# --staged). Each hook is a few lines that call its tool through the wrapper
# tool/ci_tool.sh at the package's pin, so an upgrade of the pin needs no
# reinstall and nothing is committed into the package.
#
# It writes nothing when a hook of its own is not there to replace: a hook that
# is not ours is named and left alone, and so is a core.hooksPath setting (a
# person's own choice), since git would not read the folder written here.
#
# Usage: bash tool/ci_tool.sh tool/ci/install_hooks.sh   (a package)
#        make hooks                                      (this repository)
set -euo pipefail

marker='installed by tool/ci/install_hooks.sh'

if hooks_path="$(git config --get core.hooksPath)"; then
  echo "install_hooks: core.hooksPath is set to '$hooks_path', so git does not read .git/hooks here." >&2
  echo "  Unset it to install these hooks: git config --unset core.hooksPath" >&2
  exit 1
fi

dir="$(git rev-parse --git-path hooks)"

# hook_text <name>: the hook's text; each one calls its tool through the wrapper.
hook_text() {
  case "$1" in
    commit-msg)
      printf '%s\n' '#!/bin/sh' "# whuppi/ci git hook, $marker." \
        'exec bash tool/ci_tool.sh tool/ci/check_commit_msg.sh "$1"'
      ;;
    pre-commit)
      printf '%s\n' '#!/bin/sh' "# whuppi/ci git hook, $marker." \
        'exec bash tool/ci_tool.sh tool/ci/check_tracked.sh --staged'
      ;;
  esac
}

names="commit-msg pre-commit"
foreign=0
for name in $names; do
  path="$dir/$name"
  if [ -e "$path" ] && ! grep -F -q -- "$marker" "$path"; then
    echo "install_hooks: $path is not a hook of whuppi/ci; it is left alone." >&2
    foreign=$((foreign + 1))
  fi
done
if [ "$foreign" -gt 0 ]; then
  echo "  Move or delete it, then run this again." >&2
  exit 1
fi

mkdir -p "$dir"
for name in $names; do
  hook_text "$name" > "$dir/$name"
  chmod +x "$dir/$name"
done
echo "✓ installed $names into $dir"
