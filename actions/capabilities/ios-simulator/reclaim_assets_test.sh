#!/usr/bin/env bash
# Proves reclaim_assets.sh offline. Nothing is removed for real: a stub stands in
# for csrutil (System Integrity Protection) and one for the command that runs as
# root, which runs its arguments unless asroot_noop is set, and every call is
# logged. What is proven is what the file decides:
#   asset     the asset root (depth 1, ending .asset, sip): a new folder is removed as
#             root after the machine is asked about protection; a folder there
#             before stays; an install that left nothing asks nothing; a machine
#             whose protection is on is refused; a folder outside the root is
#             refused by name; a folder still there after its removal fails
#   dyld      the dyld cache root (depth 2, any name, none): a new host/runtime folder is
#             removed as root with no protection check, and its host folder too
#             when it is empty now; a host with an older runtime stays; a folder
#             deeper than the layout and a name with a space are kept
#   table     reclaim_roots reads the table, and a root's path comes from its
#             IOS_SIMULATOR_<NAME>_ROOT when that is set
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

# fresh <case>: a state folder with an asset root and a dyld root, and a work folder.
fresh() {
  STATE="$dir/case-$1"
  export STATE
  rm -rf "$STATE"
  mkdir -p "$STATE/assets" "$STATE/dyld" "$STATE/work"
  : > "$STATE/calls"
  assets="$STATE/assets"
  dyld="$STATE/dyld"
  work="$STATE/work"
}

has_call() { grep -F -x -- "$1" "$STATE/calls" > /dev/null; }

# --- asset root -----------------------------------------------------------

fresh asset-new
folders_of "$assets" 1 > "$work/before-asset-18.6"
mkdir -p "$assets/18.6-new.asset/AssetData"
rc=0; reclaim_new 18.6 "$assets" 1 .asset sip "$work" asset 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 0 ] || fail "a new asset folder: exit $rc, want 0: $(cat "$STATE/err")"
has_call "csrutil status" || fail "the machine was not asked about protection: $(cat "$STATE/calls")"
has_call "root rm -rf $assets/18.6-new.asset" || fail "the new folder was not removed as root: $(cat "$STATE/calls")"
[ ! -e "$assets/18.6-new.asset" ] || fail "the new folder is still there"
ok "a folder the install left is removed as root after the machine says protection is off, and is gone"

fresh asset-older
mkdir -p "$assets/OLD.asset/AssetData"
folders_of "$assets" 1 > "$work/before-asset-18.6"
mkdir -p "$assets/18.6-new.asset/AssetData"
rc=0; reclaim_new 18.6 "$assets" 1 .asset sip "$work" asset 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 0 ] || fail "an older asset folder: exit $rc, want 0: $(cat "$STATE/err")"
[ -d "$assets/OLD.asset" ] || fail "a folder that was there before the install was removed"
if has_call "root rm -rf $assets/OLD.asset"; then fail "the older folder was removed: $(cat "$STATE/calls")"; fi
[ ! -e "$assets/18.6-new.asset" ] || fail "the new folder is still there"
ok "a folder that was there before the install is never removed; the one the install left is"

fresh asset-nothing
mkdir -p "$assets/OLD.asset/AssetData"
folders_of "$assets" 1 > "$work/before-asset-18.6"
rc=0; reclaim_new 18.6 "$assets" 1 .asset sip "$work" asset 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 0 ] || fail "nothing new: exit $rc, want 0: $(cat "$STATE/err")"
if has_call "csrutil status"; then fail "the machine was asked about protection with nothing new"; fi
[ -d "$assets/OLD.asset" ] || fail "a folder was removed with nothing new"
ok "an install that left no folder asks the machine nothing and removes nothing"

fresh asset-sip
printf 'System Integrity Protection status: enabled.\n' > "$STATE/sip"
: > "$work/before-asset-18.6"
mkdir -p "$assets/18.6-new.asset/AssetData"
rc=0; reclaim_new 18.6 "$assets" 1 .asset sip "$work" asset 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 1 ] || fail "protection on: exit $rc, want 1"
grep -F "can only be removed with System Integrity Protection off" "$STATE/err" > /dev/null || fail "the enabled machine was not refused: $(cat "$STATE/err")"
[ -d "$assets/18.6-new.asset" ] || fail "the folder was removed with protection on"
if has_call "root rm -rf $assets/18.6-new.asset"; then fail "the root removal ran with protection on"; fi
ok "a machine whose System Integrity Protection is on is refused with a clear line, and the folder stays"

fresh asset-outside
mkdir -p "$dir/elsewhere/X.asset/AssetData"
rc=0; reclaim_folder 18.6 "$assets" 1 .asset sip 30 "$ASROOT" "$dir/elsewhere/X.asset" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 1 ] || fail "an outside folder: exit $rc, want 1"
grep -F "is not under $assets" "$STATE/err" > /dev/null || fail "the outside folder was not refused by name: $(cat "$STATE/err")"
[ -d "$dir/elsewhere/X.asset" ] || fail "the refused folder is gone"
if has_call "root rm -rf $dir/elsewhere/X.asset"; then fail "a folder outside the root was removed"; fi
ok "a folder outside the asset root is refused by name and nothing is removed"

fresh asset-stays
touch "$STATE/asroot_noop"
: > "$work/before-asset-18.6"
mkdir -p "$assets/18.6-new.asset/AssetData"
rc=0; reclaim_new 18.6 "$assets" 1 .asset sip "$work" asset 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 1 ] || fail "a removal that did not take: exit $rc, want 1"
grep -F "$assets/18.6-new.asset is still there after its removal" "$STATE/err" > /dev/null || fail "the folder left behind is not named: $(cat "$STATE/err")"
ok "a folder still there after its removal is named and the run fails"

# --- dyld cache root ------------------------------------------------------

fresh dyld-new
folders_of "$dyld" 2 > "$work/before-dyld-18.6"
mkdir -p "$dyld/HOST-A/18.6-rt"
rc=0; reclaim_new 18.6 "$dyld" 2 any none "$work" dyld 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 0 ] || fail "a new dyld folder: exit $rc, want 0: $(cat "$STATE/err")"
[ ! -e "$dyld/HOST-A/18.6-rt" ] || fail "the new dyld folder is still there"
has_call "root rm -rf $dyld/HOST-A/18.6-rt" || fail "the new dyld folder was not removed as root: $(cat "$STATE/calls")"
has_call "root rm -rf $dyld/HOST-A" || fail "the host folder that is empty now was not removed: $(cat "$STATE/calls")"
if has_call "csrutil status"; then fail "the dyld root was checked for System Integrity Protection"; fi
ok "a new dyld folder is removed as root with no protection check, and its empty host folder with it"

fresh dyld-older
mkdir -p "$dyld/HOST-A/17.0-rt"
folders_of "$dyld" 2 > "$work/before-dyld-18.6"
mkdir -p "$dyld/HOST-A/18.6-rt"
rc=0; reclaim_new 18.6 "$dyld" 2 any none "$work" dyld 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 0 ] || fail "an older dyld folder: exit $rc, want 0: $(cat "$STATE/err")"
[ -d "$dyld/HOST-A/17.0-rt" ] || fail "a dyld folder that was there before the install was removed"
if has_call "root rm -rf $dyld/HOST-A/17.0-rt"; then fail "the older dyld folder was removed: $(cat "$STATE/calls")"; fi
if has_call "root rm -rf $dyld/HOST-A"; then fail "a host folder that still holds an older runtime was removed: $(cat "$STATE/calls")"; fi
[ -d "$dyld/HOST-A" ] || fail "the host folder that holds an older runtime is gone"
ok "a dyld folder that was there before the install stays, and so does a host folder that still holds one"

fresh dyld-shape
mkdir -p "$dyld/HOST-A/17.0-rt"
folders_of "$dyld" 2 > "$work/before-dyld-18.6"
mkdir -p "$dyld/HOST-A/17.0-rt/SUB" "$dyld/HOST-B/BAD NAME"
rc=0; reclaim_new 18.6 "$dyld" 2 any none "$work" dyld 30 "$ASROOT" > "$STATE/out" 2> "$STATE/err" || rc=$?
[ "$rc" = 0 ] || fail "a layout that differs: exit $rc, want 0: $(cat "$STATE/err")"
[ -d "$dyld/HOST-A/17.0-rt/SUB" ] || fail "a folder deeper than the layout was removed"
[ -d "$dyld/HOST-A/17.0-rt" ] || fail "an older runtime folder was removed to reach a deeper folder"
[ -d "$dyld/HOST-B/BAD NAME" ] || fail "a folder whose name is not the layout's was removed"
if has_call "root rm -rf $dyld/HOST-A/17.0-rt/SUB" || has_call "root rm -rf $dyld/HOST-B/BAD NAME"; then fail "a folder of a differing layout was removed: $(cat "$STATE/calls")"; fi
grep -F "kept: $dyld/HOST-A/17.0-rt/SUB" "$STATE/out" > /dev/null || fail "the deeper folder was not said to be kept: $(cat "$STATE/out")"
ok "a layout that differs leaves its folder in place and says so; nothing else is removed for it"

# --- the table ------------------------------------------------------------

table="$dir/roots.txt"
printf '# a comment\nasset /a/root 1 .asset sip\ndyld /d/root 2 any none\n' > "$table"
got="$(reclaim_roots "$table")"
[ "$(sed -n 1p <<< "$got")" = "$(printf 'asset\t/a/root\t1\t.asset\tsip')" ] || fail "the asset line is not read: $got"
[ "$(sed -n 2p <<< "$got")" = "$(printf 'dyld\t/d/root\t2\tany\tnone')" ] || fail "the dyld line is not read: $got"
override="$(IOS_SIMULATOR_DYLD_ROOT=/other reclaim_roots "$table" | sed -n 2p)"
[ "$override" = "$(printf 'dyld\t/other\t2\tany\tnone')" ] || fail "the environment did not replace the dyld root: $override"
ok "the table gives each root its name, path, depth, ending and protection, and the environment replaces a path"

echo "reclaim_assets_test: all cases pass"
