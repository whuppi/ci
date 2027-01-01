#!/usr/bin/env bash
# Tests: asif_to_raw.py
# Proves the ASIF converter offline. fixtures/small.asif.gz was made by Apple's
# `diskutil image create from` out of the raw disk this test writes again, so the
# comparison is with Apple's own reading of the format. A second image is put together
# here for what the small one lacks: two directories of which the newer counts, chunks
# that were never written, and an entry behind the first bitmap of a table.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# run <expected exit> <text of the output> <arguments…>
run() {
  local want="$1" text="$2" got=0
  shift 2
  python3 "$here/asif_to_raw.py" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want, for $*"; }
  [ -z "$text" ] || grep -F -- "$text" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "the output lacks: $text"; }
}

python3 - "$dir" <<'PYTHON'
import struct, sys
folder = sys.argv[1]
MB = 1 << 20

def disk(name, size, parts):
    with open(f"{folder}/{name}", "wb") as out:
        out.truncate(size)
        for place, data in parts:
            out.seek(place)
            out.write(data)

# The raw disk Apple's tool made fixtures/small.asif.gz from.
disk("small.want", 3 * MB + 5 * 512, [(512, b"EFI PART"), (MB + 7, b"the second chunk"), (3 * MB + 4 * 512, b"the last sector")])

# The image put together here: chunk 0 and chunk 2050 of the disk are written.
size = 2060 * MB
header = struct.pack(">4sIII2Q16sQQIH", b"shdw", 1, 512, 0, 512, 262656, bytes(16), size // 512, 1 << 43, MB, 512)
DONE = 1 << 62
disk("sparse.asif", 6 * MB, [
    (0, header),
    (512, struct.pack(">2Q", 8, 2)),
    (262656, struct.pack(">2Q", 7, 1)),
    (2 * MB, struct.pack(">Q", DONE | 3)),
    (2 * MB + 8 * 2048, struct.pack(">Q", DONE | 5)),
    (2 * MB + 8 * 2051, struct.pack(">Q", DONE | 4)),
    (3 * MB + 4096, b"EFI PART"),
    (4 * MB, b"behind the bitmap"),
    (5 * MB, b"a bitmap, never a part of the disk"),
])
disk("sparse.want", size, [(4096, b"EFI PART"), (2050 * MB, b"behind the bitmap")])
disk("no-table.asif", 4 * MB, [(0, header), (512, struct.pack(">2Q", 8, 2)), (2 * MB, struct.pack(">Q", DONE | 3)), (3 * MB, b"text")])
disk("short.asif", 3 * MB + 8192, [(0, header), (512, struct.pack(">2Q", 8, 2)), (2 * MB, struct.pack(">Q", DONE | 3)), (3 * MB + 4096, b"EFI PART")])
disk("short.want", size, [(4096, b"EFI PART")])
disk("cut.asif", 3 * MB, [(0, header), (512, struct.pack(">2Q", 8, 2)), (2 * MB, struct.pack(">Q", DONE | 3))])
PYTHON

gzip -d -c "$here/fixtures/small.asif.gz" > "$dir/small.asif"
run 0 "the raw disk has 3148288 bytes" "$dir/small.asif" "$dir/small.raw"
cmp "$dir/small.raw" "$dir/small.want" || fail "Apple's image came out changed"
ok "an image of Apple's own tool gives back the disk it was made from"

run 0 "2097152 of them" "$dir/sparse.asif" "$dir/sparse.raw"
cmp "$dir/sparse.raw" "$dir/sparse.want" || fail "the sparse image came out wrong"
[ "$(du -k "$dir/sparse.raw" | cut -f1)" -lt 102400 ] || fail "the holes were written: $(du -k "$dir/sparse.raw")"
ok "the newer directory counts, bitmaps are skipped, a table at 4096 bytes is found, and holes stay holes"

run 0 "8192 of them" "$dir/short.asif" "$dir/short.raw"
cmp "$dir/short.raw" "$dir/short.want" || fail "an image that ends inside its last chunk came out wrong"
ok "an image that ends inside its last chunk is read as far as it goes"

run 1 "no EFI PART at its second sector" "$dir/no-table.asif" "$dir/none.raw"
run 1 "this is no ASIF image" "$dir/small.want" "$dir/none.raw"
run 1 "inside a chunk it says it has" "$dir/cut.asif" "$dir/none.raw"
[ -z "$(find "$dir" -name 'none*')" ] || fail "a failed conversion left a file"
ok "a disk with no partition table, another file and an image that was cut off are red and leave no disk"

run 0 "" --check "$dir/small.want"
run 1 "it starts with b'shdw'" --check "$dir/small.asif"
ok "a disk can be checked by itself"
echo "asif_to_raw_test: all cases pass"
