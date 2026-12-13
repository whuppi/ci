#!/usr/bin/env bash
# Proves reclaim_assets.sh offline. Nothing is removed for real: a stub stands in
# for csrutil (System Integrity Protection) and one for the command that runs as
# root, which runs its arguments unless asroot_noop is set, and every call is
# logged. What is proven is what the file decides:
#   new       a folder the install left is removed as root, after the machine is
#             asked about protection, and is gone
#   older     a folder that was there before the install is never removed
#   nothing   an install that left no folder asks the machine nothing
#   sip       a machine whose System Integrity Protection is on is refused, and
#             the folder stays
#   outside   a folder outside the asset root is refused by name
#   stays     a folder still there after its removal fails the run, by name
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/reclaim_assets.sh"

dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/bin/csrutil" <<'STUB'
#!/usr/bin/env bash
echo "csrutil $*" >> "$STATE/calls"
if [ -e "$STATE/sip" ]; then cat "$STATE/sip"; else echo "System Integrity Protection status: disabled."; fi
STUB

cat > "$dir/bin/asroot" <<'STUB'
#!/usr/bin/env bash
echo "root $*" >> "$STATE/calls"
[ ! -e "$STATE/asroot_noop" ] || exit 0
exec "$@"
STUB
chmod +x "$dir/bin"/*
PATH="$dir/bin:$PATH"
ASROOT="$dir/bin/asroot"

# fresh <case>: a state folder with an asset root and a work folder.
fresh() {
  STATE="$dir/case-$1"
  export STATE
  rm -rf "$STATE"
  mkdir -p "$STATE/assets" "$STATE/work"
  : > "$STATE/calls"
  asset_root="$STATE/assets"
  work="$STATE/work"
}

has_call() { grep -F -x -- "$1" "$STATE/calls" > /dev/null; }

# --- a folder the install left is removed ---------------------------------

fresh new
: > "$work/assets-before-18.6"
mkdir -p "$asset_root/18.6-new.asset/AssetData"
rc=0; reclaim_new_assets 18.6 "$asset_root" "$work" 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 0 ] || fail "a new folder: exit $rc, want 0: $(cat "$STATE/err")"
has_call "csrutil status" || fail "the machine was not asked about protection: $(cat "$STATE/calls")"
has_call "root rm -rf $asset_root/18.6-new.asset" || fail "the new folder was not removed as root: $(cat "$STATE/calls")"
[ ! -e "$asset_root/18.6-new.asset" ] || fail "the new folder is still there"
ok "a folder the install left is removed as root after the machine says protection is off, and is gone"

# --- a folder there before the install is kept ----------------------------

fresh older
mkdir -p "$asset_root/OLD.asset/AssetData"
assets_of "$asset_root" > "$work/assets-before-18.6"
mkdir -p "$asset_root/18.6-new.asset/AssetData"
rc=0; reclaim_new_assets 18.6 "$asset_root" "$work" 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 0 ] || fail "an older folder: exit $rc, want 0: $(cat "$STATE/err")"
[ -d "$asset_root/OLD.asset" ] || fail "a folder that was there before the install was removed"
if has_call "root rm -rf $asset_root/OLD.asset"; then fail "the older folder was removed: $(cat "$STATE/calls")"; fi
[ ! -e "$asset_root/18.6-new.asset" ] || fail "the new folder is still there"
ok "a folder that was there before the install is never removed; the one the install left is"

# --- nothing new is asked and removed -------------------------------------

fresh nothing
mkdir -p "$asset_root/OLD.asset/AssetData"
assets_of "$asset_root" > "$work/assets-before-18.6"
rc=0; reclaim_new_assets 18.6 "$asset_root" "$work" 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 0 ] || fail "nothing new: exit $rc, want 0: $(cat "$STATE/err")"
if has_call "csrutil status"; then fail "the machine was asked about protection with nothing new"; fi
[ -d "$asset_root/OLD.asset" ] || fail "a folder was removed with nothing new"
ok "an install that left no folder asks the machine nothing and removes nothing"

# --- protection on: refused, the folder stays -----------------------------

fresh sip
printf 'System Integrity Protection status: enabled.\n' > "$STATE/sip"
: > "$work/assets-before-18.6"
mkdir -p "$asset_root/18.6-new.asset/AssetData"
rc=0; reclaim_new_assets 18.6 "$asset_root" "$work" 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 1 ] || fail "protection on: exit $rc, want 1"
grep -F "can only be removed with System Integrity Protection off" "$STATE/err" > /dev/null || fail "the enabled machine was not refused: $(cat "$STATE/err")"
[ -d "$asset_root/18.6-new.asset" ] || fail "the folder was removed with protection on"
if has_call "root rm -rf $asset_root/18.6-new.asset"; then fail "the root removal ran with protection on"; fi
ok "a machine whose System Integrity Protection is on is refused with a clear line, and the folder stays"

# --- a folder outside the asset root is refused ---------------------------

fresh outside
mkdir -p "$dir/elsewhere/X.asset/AssetData"
rc=0; reclaim_asset 18.6 "$asset_root" 30 "$ASROOT" "$dir/elsewhere/X.asset" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 1 ] || fail "an outside folder: exit $rc, want 1"
grep -F "is not one folder named <hash>.asset under $asset_root" "$STATE/err" > /dev/null || fail "the outside folder was not refused by name: $(cat "$STATE/err")"
[ -d "$dir/elsewhere/X.asset" ] || fail "the refused folder is gone"
if has_call "root rm -rf $dir/elsewhere/X.asset"; then fail "a folder outside the root was removed"; fi
ok "a folder outside the asset root is refused by name and nothing is removed"

# --- still there after the removal: named, the run fails ------------------

fresh stays
touch "$STATE/asroot_noop"
: > "$work/assets-before-18.6"
mkdir -p "$asset_root/18.6-new.asset/AssetData"
rc=0; reclaim_new_assets 18.6 "$asset_root" "$work" 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 1 ] || fail "a removal that did not take: exit $rc, want 1"
grep -F "the asset folder $asset_root/18.6-new.asset is still there after its removal" "$STATE/err" > /dev/null || fail "the folder left behind is not named: $(cat "$STATE/err")"
ok "a folder still there after its removal is named and the run fails"

echo "reclaim_assets_test: all cases pass"
