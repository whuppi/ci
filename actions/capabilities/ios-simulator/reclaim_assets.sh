#!/usr/bin/env bash
# Removes the runtime asset folders an iOS install leaves under the asset root, once the disk image is deleted.
#
# Sourced by boot_runtimes.sh, never run. Every input is an argument, so each
# function states what it reads: the asset root, the walk's work folder (where
# install_and_prove keeps the list of folders before each install), the seconds a
# short command may run, and the command prefix that removes as root (a word
# list, empty or `sudo`, never quoted by the caller).

# assets_of <asset_root>: the `<hash>.asset` folders directly under the root, one
# path per line, sorted. Empty when the root is not there.
assets_of() {
  local root="$1"
  { find "$root" -mindepth 1 -maxdepth 1 -type d -name '*.asset' 2>/dev/null || true; } | sort
}

# reclaim_asset <version> <asset_root> <short_limit> <as_root> <folder>: deletes
# one `<hash>.asset` folder directly under the root, the runtime asset an install
# left. Another folder is refused by name. The write needs root and runs only
# when System Integrity Protection says it is off, which GitHub's hosted images
# do and no one's word stands for here: the machine is asked. The folder must be
# gone afterwards.
reclaim_asset() {
  local v="$1" root="$2" limit="$3" as_cmd="$4" asset="${5%/}" rest sip ok=1
  case "$asset" in
    "$root"/*) rest="${asset#"$root"/}" ;;
    *) ok=0; rest="" ;;
  esac
  case "$rest" in
    *.asset) ;;
    *) ok=0 ;;
  esac
  case "$rest" in
    */* | '' | *[!A-Za-z0-9._-]*) ok=0 ;;
  esac
  if [ "$ok" != 1 ]; then
    echo "::error::ios-simulator: $v: '$asset' is not one folder named <hash>.asset under $root; nothing was removed" >&2
    return 1
  fi
  sip="$(csrutil status 2>/dev/null || true)"
  case "$sip" in
    *"System Integrity Protection status: disabled"*) ;;
    *)
      echo "::error::ios-simulator: $v: '$asset' can only be removed with System Integrity Protection off and this machine says: $sip" >&2
      return 1
      ;;
  esac
  echo "removing the asset Apple left: $asset"
  bounded "$limit" $as_cmd rm -rf "${asset:?reclaim_asset: no asset folder to remove}" || true
  [ ! -e "$asset" ] ||
    { echo "::error::ios-simulator: $v: the asset folder $asset is still there after its removal" >&2; return 1; }
}

# reclaim_new_assets <version> <asset_root> <work> <short_limit> <as_root>:
# removes each asset folder the install of this version left: one listed after
# the install and not before it (the list from before is in the work folder). A
# folder that was there before stays, since it belongs to the image or to an
# earlier version.
reclaim_new_assets() {
  local v="$1" root="$2" work="$3" limit="$4" as_cmd="$5" folder new bad=0
  assets_of "$root" > "$work/assets-after-$v"
  new="$(grep -vxF -f "$work/assets-before-$v" "$work/assets-after-$v" || true)"
  while IFS= read -r folder; do
    [ -n "$folder" ] || continue
    reclaim_asset "$v" "$root" "$limit" "$as_cmd" "$folder" || bad=1
  done <<< "$new"
  return "$bad"
}
