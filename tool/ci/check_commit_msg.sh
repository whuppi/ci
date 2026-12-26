#!/usr/bin/env bash
# Checks a commit message: the commit-msg hook's rules, which the hook installed
# by install_hooks.sh runs. A revert passes, since git writes its title. A merge
# commit passes only when it merges a dev or hotfix branch (the release flow);
# any other merge is refused, since branch-to-branch moves go through pull
# requests. Every other message is checked for its first line by check_title.sh,
# so the type list has one implementation. Before all of that, every message
# passes check_commit_people.sh: a person authors every commit.
#
# Usage: check_commit_msg.sh <message-file>   (git passes the file)
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 <message-file>" >&2
  exit 2
fi
if [ ! -f "$1" ] || [ ! -r "$1" ]; then
  echo "check_commit_msg: cannot read $1" >&2
  exit 2
fi

here="$(cd "$(dirname "$0")" && pwd)"

# Who authors the commit and whom its trailers name, for every message, a merge
# or a revert included.
bash "$here/check_commit_people.sh" --message "$1"

msg="$(head -n 1 "$1")"
release_merge='^Merge (branch |remote-tracking branch ).*(dev|hotfix)'

case "$msg" in
  "Revert "*) exit 0 ;;  # passes: git writes a revert's title
  "Merge "*)
    if [[ "$msg" =~ $release_merge ]]; then
      exit 0  # passes: a release merge has git's own title
    fi
    echo "ERROR: Merge commits are not allowed." >&2
    echo "  Use GitHub PRs for branch-to-branch promotions." >&2
    echo "  Exception: 'git merge dev' on prod is allowed for releases." >&2
    exit 1
    ;;
esac

if ! TITLE="$msg" bash "$here/check_title.sh"; then
  echo "  Your commit message: $msg" >&2
  exit 1
fi
