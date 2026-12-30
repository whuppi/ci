#!/usr/bin/env bash
# Checks that a repository tracks no file git would ignore, and no secret-like
# file. A tracked file that matches an ignore rule was force-added, so the
# ignore rule no longer protects it; a secret-like file is refused whether or
# not an ignore rule names it. Every finding is printed with its reason.
#
# The Xcode project of an example app that names an Apple team is refused too: the
# team is one person's, and with it nobody else can run the example on a phone. Give
# it to the build instead (Xcode's own setting on the command line, or a local
# .xcconfig that git ignores). An app that signs its own releases names its team: only a
# project under a folder whose name starts with `example` is read.
#
# --staged checks only what the index would commit (git diff --cached), which
# is what the pre-commit hook runs: a secret caught there never reaches a pull
# request. A file already tracked is checked by the default mode, in CI.
#
# The secret patterns are the data block below: basenames, matched by git's
# glob pathspecs so a pattern names a file at any depth, and the exceptions
# that stay committed.
#
# Usage: check_tracked.sh [--staged] [root]
#   default root: the repository the command runs in
set -euo pipefail

usage() { echo "usage: $0 [--staged] [root]" >&2; }

staged=0
if [ "${1:-}" = "--staged" ]; then
  staged=1
  shift
fi
if [ "$#" -gt 1 ]; then
  usage
  exit 2
fi

# ── data ─────────────────────────────────────────────────────────────
secret_patterns=(
  '*.pem' '*.key' '*.p12' '*.pfx' '*.keystore' '*.jks'
  'id_rsa' 'id_dsa' 'id_ecdsa' 'id_ed25519'
  '.netrc' '*.token' 'token.txt' 'tokens.json' 'credentials.json'
  '.env' '.env.*'
)
secret_exceptions=(
  '.env.example' '.env.template' '.env.sample'
)
# ── end of data ──────────────────────────────────────────────────────

root="${1:-$(git rev-parse --show-toplevel)}"
[ -d "$root" ] && [ -r "$root" ] || { echo "check_tracked: no such folder: $root" >&2; exit 2; }
cd "$root" || { echo "check_tracked: cannot enter $root" >&2; exit 2; }

# secret_hits <pathspec>...: the files that match, one per line. A staged check
# reads the index's diff, the default reads the tracked files.
secret_hits() {
  if [ "$staged" -eq 1 ]; then
    git diff --cached --name-only --diff-filter=ACMR -z -- "$@" | tr '\0' '\n'
  else
    git ls-files -z -- "$@" | tr '\0' '\n'
  fi
}

# ignored_hits: the files that an ignore rule matches and the index holds.
ignored_hits() {
  if [ "$staged" -eq 1 ]; then
    git diff --cached --name-only --diff-filter=ACMR -z | git check-ignore --no-index --stdin -z | tr '\0' '\n' || true
  else
    git ls-files -ci --exclude-standard
  fi
}

bad=0

ignored="$(ignored_hits)"
while IFS= read -r file; do
  [ -n "$file" ] || continue
  echo "::error::tracked but ignored by .gitignore: $file" >&2
  bad=1
done <<< "$ignored"

excludes=()
for ex in "${secret_exceptions[@]}"; do
  excludes+=(":(exclude,glob)**/$ex")
done
for pat in "${secret_patterns[@]}"; do
  hits="$(secret_hits ":(glob)**/$pat" "${excludes[@]}")"
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    echo "::error::secret-like file tracked (matches $pat): $file" >&2
    bad=1
  done <<< "$hits"
done

secrets_bad="$bad"
while IFS= read -r file; do
  [ -n "$file" ] || continue
  # A staged check reads the index, where the commit takes its text from.
  if [ "$staged" -eq 1 ]; then text="$(git show ":$file")"; else text="$(cat "$file")"; fi
  while IFS=: read -r line _; do
    [ -n "$line" ] || continue
    echo "::error::$file:$line: an example app names an Apple team; take the line out and give the team to the build" >&2
    bad=1
  done <<< "$(grep -nE 'DEVELOPMENT_TEAM = "?[A-Z0-9]+"?;' <<< "$text" || true)"
done <<< "$(secret_hits ':(glob)**/example*/**/project.pbxproj')"
if [ "$secrets_bad" -eq 0 ] && [ "$bad" -ne 0 ]; then exit 1; fi

if [ "$bad" -ne 0 ]; then
  echo "::error::check_tracked: remove the file from the index with git rm --cached, and keep it out of commits" >&2
  exit 1
fi
if [ "$staged" -eq 1 ]; then
  echo "✓ no ignored or secret-like file is staged"
else
  echo "✓ no ignored or secret-like file is tracked"
fi
