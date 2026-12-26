#!/usr/bin/env bash
# Removes what an iOS install and its first boot leave under the roots of reclaim_roots.txt, once the device is deleted.
#
# Sourced by boot_runtimes.sh, never run. Every input is an argument, so each
# function states what it reads. A root is one line of reclaim_roots.txt: its
# path, the depth of the folder a version leaves in it, the ending its name must
# have (any: no ending), and whether System Integrity Protection must be off to
# remove it.
#
# The depth is what CoreSimulator's cache layout is: the host OS build, then the
# runtime, under the dyld cache root (depth 2); one <hash>.asset folder per runtime
# directly under the asset root (depth 1). A layout that differs leaves its folder
# in place and is said so on standard output; nothing else is removed for it.
#
# The walk takes a list of the folders before each install (folders_of) and, after
# the delete, removes the new ones (reclaim_new). A folder there before the install
# is never removed.

# reclaim_roots <table>: one line per root of the table, tab separated: name,
# path, depth, ending and protected. The path is taken from the environment when
# IOS_SIMULATOR_<NAME>_ROOT is set.
reclaim_roots() {
  local name path depth ending protected key var val
  while read -r name path depth ending protected; do
    case "$name" in '' | '#'*) continue ;; esac
    key="$(printf '%s' "$name" | tr 'a-z' 'A-Z')"
    var="IOS_SIMULATOR_${key}_ROOT"
    val="${!var-}"
    [ -n "$val" ] || val="$path"
    printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$val" "$depth" "$ending" "$protected"
  done < "$1"
}

# folders_of <root> <depth>: every folder from depth 1 to one level below the
# layout's depth under the root, one path per line, sorted. The level below is
# listed so that a folder that differs from the layout is seen, and said so. Empty
# when the root is not there.
folders_of() {
  { find "$1" -mindepth 1 -maxdepth $(( $2 + 1 )) -type d 2>/dev/null || true; } | sort
}

# depth_under <root> <folder>: the depth of a folder under a root: 1 for a folder
# directly under it, 2 for one below that.
depth_under() {
  local rel="${2#"$1"/}"
  echo $(( $(printf '%s' "$rel" | tr -cd '/' | wc -c) + 1 ))
}

# reclaim_folder <version> <root> <depth> <ending> <protected> <limit> <as_cmd> <folder>:
# deletes one folder under a root. A folder outside the root is refused by name.
# A folder that is not the layout (its depth, its ending, its characters) is kept
# and said so. The SIP check applies only to a root marked sip, which is the asset
# root under /System; the dyld cache root under /Library is not checked. The write
# needs root. The folder must be gone afterwards.
reclaim_folder() {
  local v="$1" root="$2" depth="$3" ending="$4" protected="$5" limit="$6" as_cmd="$7" folder="${8%/}" rel sip named=1
  case "$folder" in
    "$root"/*) rel="${folder#"$root"/}" ;;
    *)
      echo "::error::ios-simulator: $v: '$folder' is not under $root; nothing was removed" >&2
      return 1
      ;;
  esac
  if [ "$ending" != any ]; then
    case "$rel" in *"$ending") ;; *) named=0 ;; esac
  fi
  if [ "$(depth_under "$root" "$folder")" != "$depth" ] || [ "$named" != 1 ] ||
    [ -n "$(printf '%s' "$rel" | tr -d 'A-Za-z0-9._/-')" ]; then
    echo "kept: $folder is not the $depth-deep folder ending $ending this walk removes under $root"
    return 0  # passes: a folder of another shape is named and kept, never removed
  fi
  if [ "$protected" = sip ]; then
    sip="$(csrutil status 2>/dev/null || true)"
    case "$sip" in
      *"System Integrity Protection status: disabled"*) ;;
      *)
        echo "::error::ios-simulator: $v: '$folder' can only be removed with System Integrity Protection off and this machine says: $sip" >&2
        return 1
        ;;
    esac
  fi
  echo "removing what the install left: $folder"
  bounded "$limit" $as_cmd rm -rf "${folder:?reclaim_folder: no folder to remove}" || true
  [ ! -e "$folder" ] ||
    { echo "::error::ios-simulator: $v: $folder is still there after its removal" >&2; return 1; }
}

# reclaim_new <version> <root> <depth> <ending> <protected> <work> <name> <limit> <as_cmd>:
# removes what the install of this version and its first boot left under one root:
# the folders listed after the removal and not before the install (the list from
# before is in the work folder, as before-<name>-<version>). A new folder of the
# root's depth is removed. A new folder shallower than that is removed when it is
# empty now, since the removal may have emptied it; the deepest goes first, so a
# chain of folders the install made empties from the bottom. Anything there
# before stays.
reclaim_new() {
  local v="$1" root="$2" depth="$3" ending="$4" protected="$5" work="$6" name="$7" limit="$8" as_cmd="$9"
  local folder new bad=0 d
  folders_of "$root" "$depth" > "$work/after-$name-$v"
  new="$(grep -vxF -f "$work/before-$name-$v" "$work/after-$name-$v" || true)"
  while IFS= read -r folder; do
    [ -n "$folder" ] || continue
    d="$(depth_under "$root" "$folder")"
    if [ "$d" -gt "$depth" ]; then
      [ -e "$folder" ] && echo "kept: $folder is deeper than the $depth-deep layout this walk removes under $root"
      continue
    fi
    [ "$d" = "$depth" ] || continue
    reclaim_folder "$v" "$root" "$depth" "$ending" "$protected" "$limit" "$as_cmd" "$folder" || bad=1
  done <<< "$new"
  while IFS= read -r folder; do
    [ -n "$folder" ] || continue
    d="$(depth_under "$root" "$folder")"
    [ "$d" -lt "$depth" ] || continue
    [ -d "$folder" ] && [ -z "$(ls -A "$folder")" ] || continue  # passes: only an emptied folder is removed
    reclaim_folder "$v" "$root" "$d" any none "$limit" "$as_cmd" "$folder" || bad=1
  done <<< "$(sort -r <<< "$new")"
  return "$bad"  # passes: 1 when a folder could not be reclaimed
}
