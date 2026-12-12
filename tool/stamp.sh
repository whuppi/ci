#!/usr/bin/env bash
# shellcheck shell=bash
# Copies the stamped tool/ files of one release of this repository into a
# package's tool/.
# Canonical: whuppi/ci/tool/stamp.sh. This script stamps itself: it is a line of
# tool/stamped-files.txt, so after the first stamp a package carries and runs
# its own copy. Edit the canonical + re-stamp — never a stamped copy. pr-checks
# fails a package whose copy drifted from the tag it pins.
#
# Run from a package's root:
#   bash tool/stamp.sh            # the ref the package's workflows pin
#   bash tool/stamp.sh --check    # what drifted, copying nothing
# A package with no stamped copy yet runs the one from a checkout of this
# repository, naming the tag:
#   STAMP_REF=<tag> bash <checkout>/tool/stamp.sh
# A package that wants `make stamp` adds the target to its own Makefile (this
# repository stamps no Makefile part):
#   stamp:
#         @bash tool/stamp.sh
#
# The ref: STAMP_REF when set; else the ref after `@` of every
# `uses: <repository>/...@<ref>` line of the package's .github/workflows/*.yml.
# All must agree, else every file and ref is printed and the script stops. A
# discovered `main` is refused: a moving ref is not a pin; STAMP_REF=main is the
# way to name that ref on purpose.
#
# The files: the tool/stamped-files.txt inside the archive decides the set.
# Every path it names is copied into tool/, folders created, the executable bit
# kept; a file the manifest names that the archive lacks is an error. One line
# per file: `stamped <path>` or `unchanged <path>`. --check copies nothing and
# prints `differs <path>` or `missing <path>` for the files that are not an
# exact copy, exiting 1: the same judgement as the stamped-gates step of
# pr-checks.yml.
#
# Why this download is plain https, where fetch_verified.sh is the only door
# for a binary: fetch_verified.sh refuses anything without a pinned sha256, and
# GitHub publishes no hash for a tag's source archive. The pin here is the ref
# itself — an immutable release tag — fetched over https with a CA-checked
# certificate from STAMP_REPOSITORY (default whuppi/ci) and nowhere else.
# STAMP_ARCHIVE=<path to a tar.gz> takes a local archive and opens no
# connection, which is what the test of this script uses.
#
# Usage: stamp.sh [--check]    (from a package's root)
set -euo pipefail

check=0
case "${1-}" in
  "") : ;;
  --check) check=1 ;;
  *) echo "usage: $0 [--check]" >&2; exit 2 ;;
esac

repository="${STAMP_REPOSITORY:-whuppi/ci}"
archive="${STAMP_ARCHIVE:-}"
ref="${STAMP_REF:-}"
discovered=0

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

if [ -z "$ref" ]; then
  pairs=""
  for f in .github/workflows/*.yml; do
    [ -f "$f" ] || continue
    while IFS= read -r line; do
      body="${line#"${line%%[![:space:]]*}"}"
      case "$body" in '#'*) continue ;; esac
      case "$body" in *uses:*"$repository"*"@"*) ;; *) continue ;; esac
      tail="${body#*"$repository"}"
      tail="${tail#*@}"
      tail="${tail%%[[:space:]]*}"
      [ -n "$tail" ] || continue
      pairs="$pairs$f $tail"$'\n'
    done < "$f"
  done
  if [ -z "$pairs" ]; then
    echo "no $repository uses: line in .github/workflows/*.yml — pass STAMP_REF=<tag>" >&2
    exit 1
  fi
  bad=0
  while IFS=' ' read -r seen_file seen_ref; do
    [ -n "$seen_ref" ] || continue
    if [ -z "$ref" ]; then
      ref="$seen_ref"
    elif [ "$seen_ref" != "$ref" ]; then
      bad=1
    fi
  done <<< "$pairs"
  if [ "$bad" = 1 ]; then
    echo "the package names $repository at more than one ref:" >&2
    while IFS=' ' read -r seen_file seen_ref; do
      [ -n "$seen_ref" ] || continue
      echo "  $seen_file: $seen_ref" >&2
    done <<< "$pairs"
    echo "pin one release tag everywhere, or pass STAMP_REF=<tag>" >&2
    exit 1
  fi
  discovered=1
fi

if [ "$discovered" = 1 ] && [ "$ref" = main ]; then
  echo "refused: the package pins $repository at main — a moving ref is not a pin; pass STAMP_REF=<tag>" >&2
  exit 1
fi

if [ -z "$archive" ]; then
  archive="$tmp/source.tar.gz"
  url="https://github.com/$repository/archive/$ref.tar.gz"
  echo "fetching $url"
  curl -fsSL --retry 3 --connect-timeout 10 --max-time 600 -o "$archive" "$url" \
    || { echo "download failed: $url" >&2; exit 1; }
fi
[ -f "$archive" ] || { echo "no such archive: $archive" >&2; exit 1; }

tree="$tmp/tree"
mkdir -p "$tree"
tar -xzf "$archive" -C "$tree" --strip-components 1 \
  || { echo "cannot unpack $archive" >&2; exit 1; }
manifest="$tree/tool/stamped-files.txt"
[ -f "$manifest" ] || { echo "the archive holds no tool/stamped-files.txt — not a $repository source archive?" >&2; exit 1; }

drift=0
absent=0
n_stamped=0
n_unchanged=0
while IFS= read -r f; do
  case "$f" in '' | '#'*) continue ;; esac
  src="$tree/tool/$f"
  dst="tool/$f"
  if [ ! -f "$src" ]; then
    echo "error: the manifest names tool/$f, which the archive lacks" >&2
    absent=$((absent + 1))
    continue
  fi
  if [ -f "$dst" ] && cmp -s "$src" "$dst"; then
    # --check judges content alone, as pr-checks does, and changes nothing.
    if [ "$check" = 0 ] && [ -x "$src" ] && [ ! -x "$dst" ]; then
      chmod +x "$dst"
      echo "stamped $dst"
      n_stamped=$((n_stamped + 1))
    else
      echo "unchanged $dst"
      n_unchanged=$((n_unchanged + 1))
    fi
    continue
  fi
  if [ "$check" = 1 ]; then
    if [ -f "$dst" ]; then
      echo "differs $dst"
    else
      echo "missing $dst"
    fi
    drift=$((drift + 1))
    continue
  fi
  mkdir -p "$(dirname "$dst")"
  cp -pf "$src" "$dst"
  echo "stamped $dst"
  n_stamped=$((n_stamped + 1))
done < "$manifest"

if [ "$absent" -gt 0 ]; then
  echo "error: $absent file(s) the manifest names are absent from $repository@$ref" >&2
  exit 1
fi
if [ "$check" = 1 ]; then
  if [ "$drift" -gt 0 ]; then
    echo "$drift file(s) are not the copies of $repository@$ref — run: bash tool/stamp.sh" >&2
    exit 1
  fi
  echo "tool/ matches $repository@$ref"
else
  echo "done: $n_stamped stamped, $n_unchanged unchanged, from $repository@$ref"
fi
