"""Seals the encrypted pieces of an image, and checks them before they are decrypted.

The seal is an HMAC-SHA256 over each piece, with the image's id, the piece's number
and the count of pieces, so a piece that was changed, moved or taken from another
image does not pass. Its key is derived from MACOS_VM_IMAGE_KEY, which is read from
the environment only.

index.txt holds two words per line: `format 1`, `id <32 hex>`, `pieces <count>`, then
`<piece name> <HMAC in hex>` for each piece in order.

Usage: image_pieces.py seal <folder>       writes <folder>/index.txt
       image_pieces.py names <folder>      prints the pieces index.txt lists
       image_pieces.py check <folder>      checks every piece index.txt lists
       image_pieces.py layers <manifest>   prints `<name> <digest>` of each layer
"""
import hashlib
import hmac
import json
import os
import re
import secrets
import sys

PIECE = r"piece-[0-9]{4}\.bin"


def fail(text):
    sys.exit(f"::error::macos-vm: {text}")


def seal_key():
    key = os.environ.get("MACOS_VM_IMAGE_KEY", "")
    if not key:
        fail("MACOS_VM_IMAGE_KEY is not set: the image is encrypted and needs its key")
    return hashlib.pbkdf2_hmac("sha256", key.encode(), b"macos-vm image seal", 600000)


def seal(key, path, image_id, number, count):
    mac = hmac.new(key, f"macos-vm {image_id} {number} of {count}\n".encode(), hashlib.sha256)
    with open(path, "rb") as piece:
        while block := piece.read(1 << 20):
            mac.update(block)
    return mac.hexdigest()


def read_index(folder):
    path = os.path.join(folder, "index.txt")
    if not os.path.isfile(path):
        fail(f"{folder} holds no index.txt")
    with open(path, encoding="ascii", errors="replace") as index:
        rows = [line.split() for line in index.read().splitlines()]
    if any(len(row) != 2 for row in rows) or [row[0] for row in rows[:3]] != ["format", "id", "pieces"]:
        fail("index.txt is not the index of an image")
    if rows[0][1] != "1":
        fail(f"index.txt has the format {rows[0][1]}; this script reads format 1")
    image_id, pieces = rows[1][1], rows[3:]
    wanted = [f"piece-{number:04d}.bin" for number in range(1, len(pieces) + 1)]
    if not pieces or rows[2][1] != str(len(pieces)) or [row[0] for row in pieces] != wanted:
        fail("index.txt does not list its pieces in order")
    return image_id, pieces


def write_seals(folder):
    names = sorted(name for name in os.listdir(folder) if re.fullmatch(PIECE, name))
    key, image_id = seal_key(), secrets.token_hex(16)
    lines = ["format 1", f"id {image_id}", f"pieces {len(names)}"]
    for number, name in enumerate(names, 1):
        lines.append(f"{name} {seal(key, os.path.join(folder, name), image_id, number, len(names))}")
    with open(os.path.join(folder, "index.txt"), "w", encoding="ascii") as index:
        index.write("\n".join(lines) + "\n")


def check_seals(folder):
    image_id, pieces = read_index(folder)
    key = seal_key()
    for number, (name, want) in enumerate(pieces, 1):
        path = os.path.join(folder, name)
        if not os.path.isfile(path):
            fail(f"{name} is missing")
        found = seal(key, path, image_id, number, len(pieces))
        if not hmac.compare_digest(found.encode(), want.encode()):
            fail(f"the seal of {name} does not match: another key made it, or the piece was changed; nothing was decrypted")


def print_layers(path):
    with open(path, encoding="utf8") as manifest:
        layers = json.load(manifest).get("layers", [])
    names = set()
    for layer in layers:
        name = layer.get("annotations", {}).get("org.opencontainers.image.title", "")
        digest = layer.get("digest", "")
        if not re.fullmatch(rf"index\.txt|{PIECE}", name) or name in names:
            fail(f"the manifest names a layer that is no piece of an image: {name!r}")
        if not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
            fail(f"the layer {name} has no sha256 digest")
        names.add(name)
        print(name, digest)
    if "index.txt" not in names:
        fail("the manifest is not the manifest of an image: it has no index.txt")


def main():
    command, target = sys.argv[1:]
    if command == "seal":
        write_seals(target)
    elif command == "names":
        for name, _ in read_index(target)[1]:
            print(name)
    elif command == "check":
        check_seals(target)
    elif command == "layers":
        print_layers(target)
    else:
        fail(f"image_pieces.py knows no command {command!r}")


main()
