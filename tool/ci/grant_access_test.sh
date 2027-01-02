#!/usr/bin/env bash
# Proves grant_access.sh offline, on a sudo that writes its words down: what each
# kind of path gets, that a folder on the way is opened for passing alone and only
# where it is closed to others, and that a missing path or another word is red.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin" "$dir/open/closed/image" "$dir/open/closed/state/qemu"
chmod 755 "$dir" "$dir/open"
chmod 750 "$dir/open/closed"
: > "$dir/open/closed/state/disk"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "$CALLS"\n' > "$dir/bin/sudo"
chmod +x "$dir/bin/sudo"

run() { : > "$dir/calls"; PATH="$dir/bin:$PATH" CALLS="$dir/calls" bash "$here/grant_access.sh" 997 "$@"; }
has() { grep -Fx -- "$1" "$dir/calls" > /dev/null || { cat "$dir/calls" >&2; fail "no call: $1"; }; }

s="$dir/open/closed/state"
run --read "$dir/open/closed/image" --write "$s/qemu" --write "$s/disk"
has "setfacl -R -m u:997:rX $dir/open/closed/image"
has "setfacl -m u:997:rwx -m d:u:997:rwx -m d:u:$(id -u):rwx $s/qemu"
has "setfacl -m u:997:rw $s/disk"
ok "a folder to read, a folder to write and a file get what each needs"
has "setfacl -m u:997:x $dir/open/closed"
if grep -F "setfacl -m u:997:x $dir/open" "$dir/calls" | grep -vF "/closed" > /dev/null; then
  fail "a folder that others already pass was opened: $(cat "$dir/calls")"
fi
if grep -F -- "-R -m u:997:rw" "$dir/calls" > /dev/null; then fail "a write reached a whole tree"; fi
ok "a folder on the way is opened for passing alone, and only a closed one"
code=0
run --read "$dir/none" > /dev/null 2>&1 || code=$?
[ "$code" = 1 ] || fail "a missing path passed ($code)"
code=0
run --execute "$s/disk" > /dev/null 2>&1 || code=$?
[ "$code" = 2 ] || fail "another word passed ($code)"
ok "a missing path and another word are red"
echo "grant_access_test: all cases pass"
