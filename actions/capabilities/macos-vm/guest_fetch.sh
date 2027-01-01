#!/usr/bin/env bash
# Fetches a row's source inside the virtual machine, by its commit, with its
# submodules, and deletes the files the tree's tool/unread.txt names, as a checkout
# on a runner would. The runner never holds the tree: it is the package's code.
# What the source-prepare words do next is the base branch's, run on that tree.
#
# Usage: guest_fetch.sh <owner/name> <commit> <package folder> <folder in it> [<word>...]
# The words after the folder are a command run in the package folder once the tree is
# there; the ci tree is at /Users/runner/ci. The tree is read from
# https://github.com/<owner/name>, with no credential.
set -euo pipefail

repository="${1:?}" commit="${2:?}" package="${3:?}" folder="${4:?}"
shift 4
tree="$package"
[ "$folder" = . ] || tree="$package/$folder"

start=$SECONDS
rm -rf "$package"
mkdir -p "$tree"
git init -q "$tree"
git -C "$tree" fetch -q --depth 1 "https://github.com/$repository" "$commit"
git -C "$tree" -c advice.detachedHead=false checkout -q FETCH_HEAD
git -C "$tree" submodule update -q --init --recursive --depth 1
(cd "$tree" && bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../row-setup/drop_unread.sh")
if [ $# -gt 0 ]; then (cd "$package" && "$@"); fi
echo "fetched: $repository at $commit in $((SECONDS - start)) seconds"
