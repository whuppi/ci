#!/usr/bin/env bash
# Proves take_results.sh offline: a good archive is placed, and a link, a path that
# leaves, an absolute path, a device file, too many bytes, a broken archive and a
# link already in the workspace are each refused, with nothing written.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# archive <file> <python that adds members to `tar`>
archive() {
  python3 - "$1" "$2" <<'PY'
import io, sys, tarfile
with tarfile.open(sys.argv[1], 'w') as tar:
    def file(name, text=b'x'):
        info = tarfile.TarInfo(name)
        info.size = len(text)
        tar.addfile(info, io.BytesIO(text))
    def link(name, target, kind=tarfile.SYMTYPE):
        info = tarfile.TarInfo(name)
        info.type = kind
        info.linkname = target
        tar.addfile(info)
    exec(sys.argv[2])
PY
}

# take <expected exit> <archive>: into a new workspace, $dir/ws.
take() {
  rm -rf "$dir/ws" "$dir/tmp" && mkdir -p "$dir/ws" "$dir/tmp"
  local want="$1" got=0
  RUNNER_TEMP="$dir/tmp" bash "$here/take_results.sh" "$dir/ws" < "$2" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want"; }
}
has() { grep -F -- "$1" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "output lacks: $1"; }; }
nothing() { [ ! -e "$dir/ws/test-results" ] || fail "$1: something was written: $(find "$dir/ws")"; }

archive "$dir/good.tar" 'file("./report.json", b"{}"); file("shots/a.png", b"png")'
take 0 "$dir/good.tar"
[ "$(cat "$dir/ws/test-results/report.json")" = "{}" ] || fail "the report was not placed"
[ "$(cat "$dir/ws/test-results/shots/a.png")" = png ] || fail "the folder was not placed"
[ -z "$(ls "$dir/tmp")" ] || fail "the new folder was left behind"
ok "a good archive is placed under test-results, and the new folder is cleared"

archive "$dir/bad.tar" 'link("l", "/etc/passwd")'
take 1 "$dir/bad.tar"; has "no regular file and no folder"; nothing "a symlink"
archive "$dir/bad.tar" 'file("a"); link("b", "a", tarfile.LNKTYPE)'
take 1 "$dir/bad.tar"; has "no regular file and no folder"; nothing "a hard link"
archive "$dir/bad.tar" 'link("pipe", "", tarfile.FIFOTYPE)'
take 1 "$dir/bad.tar"; has "no regular file and no folder"; nothing "a pipe"
archive "$dir/bad.tar" 'file("a"); file("../escaped")'
take 1 "$dir/bad.tar"; has "leaves the folder"; nothing "a path up"
[ ! -e "$dir/escaped" ] && [ ! -e "$dir/tmp/escaped" ] || fail "a file left the workspace"
archive "$dir/bad.tar" 'file("/tmp/take-results-test-abs")'
take 1 "$dir/bad.tar"; has "leaves the folder"; nothing "an absolute path"
ok "a link, a pipe, a path up and an absolute path are refused, with nothing written"

archive "$dir/big.tar" 'file("big", b"0" * 5000)'
export CI_RESULTS_BYTES_LIMIT=4000
take 1 "$dir/big.tar"; has "over 4000 bytes"; nothing "too big"
unset CI_RESULTS_BYTES_LIMIT
ok "results over the size limit are refused"

printf 'no archive' > "$dir/broken.tar"
take 1 "$dir/broken.tar"; has "cannot be read"; nothing "a broken archive"
ok "a broken archive is refused"

# A link the tree carried: nothing is written through it.
mkdir -p "$dir/elsewhere"
archive "$dir/good.tar" 'file("report.json", b"{}"); file("sub/b", b"b")'
rm -rf "$dir/ws" "$dir/tmp" && mkdir -p "$dir/ws" "$dir/tmp"
ln -s "$dir/elsewhere" "$dir/ws/test-results"
got=0
RUNNER_TEMP="$dir/tmp" bash "$here/take_results.sh" "$dir/ws" < "$dir/good.tar" > "$dir/out" 2>&1 || got=$?
[ "$got" = 1 ] || fail "test-results as a link was taken"
has "test-results is a link"
[ -z "$(ls "$dir/elsewhere")" ] || fail "a file was written through the link"
rm -rf "$dir/ws" && mkdir -p "$dir/ws/test-results"
ln -s "$dir/elsewhere" "$dir/ws/test-results/sub"
got=0
RUNNER_TEMP="$dir/tmp" bash "$here/take_results.sh" "$dir/ws" < "$dir/good.tar" > "$dir/out" 2>&1 || got=$?
[ "$got" = 1 ] || fail "a linked folder under test-results was taken"
[ -z "$(ls "$dir/elsewhere")" ] && [ ! -e "$dir/ws/test-results/report.json" ] || fail "something was written"
ok "a link in the workspace refuses the whole archive"
echo "take_results_test: all cases pass"
