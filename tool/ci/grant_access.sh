#!/usr/bin/env bash
# Gives one user of the host access to the named files and folders, with ACLs, and
# to nothing else: a folder on the way to one of them is opened for passing through
# alone. The virtual machine's user (close_host.sh) gets what its qemu opens.
#
#   --read <path>    the path and what is in it: read, and pass through folders
#   --write <path>   a file: read and write. A folder: also make files in it, and
#                    the caller's user keeps access to what is made there
#
# Linux only, with sudo and setfacl.
#
# Usage: grant_access.sh <user or uid> (--read <path> | --write <path>)...
set -euo pipefail

user="${1:?usage: grant_access.sh <user> (--read <path> | --write <path>)...}"
shift
me="$(id -u)"

# pass <path>: every folder above it lets the user through. One that everyone
# already passes stays as it is.
pass() {
  local folder
  folder="$(dirname "$1")"
  while [ "$folder" != / ] && [ "$folder" != . ]; do
    if [ -z "$(find "$folder" -maxdepth 0 -perm -o=x)" ]; then sudo setfacl -m "u:$user:x" "$folder"; fi
    folder="$(dirname "$folder")"
  done
}

while [ $# -gt 0 ]; do
  kind="$1" path="${2:?grant_access: $1 names no path}"
  shift 2
  [ -e "$path" ] || { echo "::error::grant_access: no such path: $path" >&2; exit 1; }
  pass "$path"
  case "$kind" in
    --read) sudo setfacl -R -m "u:$user:rX" "$path" ;;
    --write)
      if [ -d "$path" ]; then
        sudo setfacl -m "u:$user:rwx" -m "d:u:$user:rwx" -m "d:u:$me:rwx" "$path"
      else
        sudo setfacl -m "u:$user:rw" "$path"
      fi ;;
    *) echo "::error::grant_access: --read or --write, not '$kind'" >&2; exit 2 ;;
  esac
done
