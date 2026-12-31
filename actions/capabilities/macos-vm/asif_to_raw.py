"""Writes the raw disk that an ASIF image (Apple's sparse image format) holds.

Source of the format: the description in dissect.hypervisor by Fox-IT
(github.com/fox-it/dissect.hypervisor, dissect/hypervisor/disk/asif.py), since Apple
publishes none. This reader is written new from that description; no code is taken.

All numbers are big-endian. The header, at the start of the file, begins with `shdw`; it
gives the disk's size in blocks, the chunk size (1 MiB) and the places of two directories.
The directory with the higher version counts; the other is the one before the last
change. A directory lists the chunks that hold tables, and a table lists the chunk of the
file that holds each chunk of the disk; 0 means the chunk was never written. In a table a
group of entries is followed by one for the bitmap of the group's blocks, which is
skipped: a block that was never written reads as the zeros the file has there. The low 55
bits of an entry are the chunk's number, the others say how it was written.

A chunk that was never written stays a hole. Where the file system can share blocks
between files (btrfs), a chunk is shared and not copied, so the raw disk takes no room
beside the image; elsewhere it is copied, and a chunk of zeros stays a hole too.

The result must be a disk: the words `EFI PART` stand at its second sector, of 512 or 4096
bytes. Anything else is an error, and no output file is left.

Usage: asif_to_raw.py <image> <raw disk>     converts, then checks the raw disk
       asif_to_raw.py --check <raw disk>     checks a disk only
"""
import errno
import os
import struct
import sys

HEADER = struct.Struct(">4sIII2Q16sQQIH")
NUMBER = (1 << 55) - 1
NO_SHARING = (errno.EXDEV, errno.EINVAL, errno.ENOSYS, errno.EOPNOTSUPP)


def fail(text):
    sys.exit(f"::error::macos-vm: {text}")


def read_at(source, offset, length):
    source.seek(offset)
    data = source.read(length)
    if len(data) != length:
        fail(f"the ASIF image ends at {offset + len(data)}, inside a chunk it says it has")
    return data


def numbers(data):
    return [value & NUMBER for value in struct.unpack(f">{len(data) // 8}Q", data)]


def disk_chunks(source):
    """The disk's size, its chunk size, and (chunk of the disk, chunk of the file) pairs."""
    header = HEADER.unpack(read_at(source, 0, HEADER.size))
    magic, first, second, blocks, chunk, block = header[0], header[4], header[5], header[7], header[9], header[10]
    if magic != b"shdw":
        fail(f"this is no ASIF image: it starts with {magic!r}")
    if not chunk or not block or chunk % block or chunk % 8:
        fail(f"the ASIF header has a chunk of {chunk} and a block of {block} bytes")
    size = blocks * block

    # One bitmap chunk holds two bits for each block, so it serves this many chunks.
    group = 4 * chunk // (chunk // block)
    groups = chunk // 8 // (group + 1)
    per_table = groups * group
    count = -(-size // chunk)
    tables = -(-count // per_table)

    version = {place: struct.unpack(">Q", read_at(source, place, 8))[0] for place in (first, second)}
    directory = numbers(read_at(source, max(version, key=version.get) + 8, 8 * tables))

    def pairs():
        for index, table in enumerate(directory):
            if not table:
                continue
            entries = numbers(read_at(source, table * chunk, 8 * groups * (group + 1)))
            for number in range(min(per_table, count - index * per_table)):
                place = entries[number + number // group]
                if place:
                    yield index * per_table + number, place

    return size, chunk, pairs()


def copy_chunk(source, target, start, place, length, share):
    """Shares or copies one chunk; says whether sharing works here."""
    if share:
        done = 0
        try:
            while done < length:
                moved = os.copy_file_range(source.fileno(), target.fileno(), length - done, start + done, place + done)
                if moved == 0:
                    fail(f"the ASIF image ends at {start + done}, inside a chunk it says it has")
                done += moved
            return True
        except OSError as error:
            if error.errno not in NO_SHARING:
                raise
    data = read_at(source, start, length)
    if data.count(0) != length:
        os.pwrite(target.fileno(), data, place)
    return False


def convert(image, raw):
    part = raw + ".part"
    try:
        with open(image, "rb") as source, open(part, "wb") as target:
            size, chunk, pairs = disk_chunks(source)
            os.truncate(part, size)
            share, written = hasattr(os, "copy_file_range"), 0
            end = os.fstat(source.fileno()).st_size
            for number, place in pairs:
                length = min(chunk, size - number * chunk)
                # A published macOS 27 image ends inside its last chunk although every
                # byte of it arrived. What the file does not hold stays a hole. A chunk
                # that starts at the end or behind it is still an error.
                if 0 < end - place * chunk < length:
                    length = end - place * chunk
                share = copy_chunk(source, target, place * chunk, number * chunk, length, share)
                written += length
                if written % (4096 * chunk) == 0:
                    print(f"macos-vm: {written // 1000000} MB of the disk are written", flush=True)
        check(part)
        os.replace(part, raw)
    finally:
        if os.path.exists(part):
            os.remove(part)
    how = "shared with the image" if share else "copied"
    print(f"macos-vm: the raw disk has {size} bytes, {written} of them {how}, the rest is holes")


def check(raw):
    with open(raw, "rb") as disk:
        start = disk.read(4104)
    if b"EFI PART" not in (start[512:520], start[4096:4104]):
        fail(f"the disk has no partition table: no EFI PART at its second sector; it starts with {start[:4]!r}")


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: asif_to_raw.py <image> <raw disk> | --check <raw disk>")
    if sys.argv[1] == "--check":
        check(sys.argv[2])
    else:
        convert(sys.argv[1], sys.argv[2])


main()
