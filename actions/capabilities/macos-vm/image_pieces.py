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
       image_pieces.py stream <folder> <repository:tag> <bytes> <count>
           cuts stdin every <bytes> into <count> pieces; each is compressed, encrypted
           by openssl with the words of CIPHER_WORDS, sealed, pushed with oras and
           deleted. Then index.txt and the manifest are pushed; <folder>/manifest.json
           stays. No piece is on the disk unencrypted.
       image_pieces.py feed <folder> <repository> <manifest>
           writes the image's tar stream to stdout while the pieces come: four are
           fetched ahead, each is checked by hash and seal before it is decrypted, and
           deleted after. MACOS_VM_PIECE_LIMIT: seconds one try of one layer may take.
"""
import hashlib
import hmac
import json
import os
import re
import secrets
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

PIECE = r"piece-[0-9]{4}\.bin"
ARTIFACT = "application/vnd.whuppi.macos-vm.v1"
MANIFEST = "application/vnd.oci.image.manifest.v1+json"
AHEAD = 4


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


def sha256_file(path):
    found = hashlib.sha256()
    with open(path, "rb") as file:
        while block := file.read(1 << 20):
            found.update(block)
    return "sha256:" + found.hexdigest()


def cipher_words():
    return os.environ["CIPHER_WORDS"].split()


def push_blob(repository, path):
    digest = sha256_file(path)
    for attempt in range(1, 4):
        command = ["oras", "blob", "push", f"{repository}@{digest}", path]
        if subprocess.run(command, stdout=subprocess.DEVNULL).returncode == 0:
            return {"digest": digest, "size": os.path.getsize(path)}
        print(f"macos-vm: try {attempt} to push {os.path.basename(path)} failed", file=sys.stderr, flush=True)
    fail(f"{os.path.basename(path)} could not be pushed")


def pack_piece(source, path, size):
    """Puts the next <size> bytes of source into path, compressed and encrypted; says how many came."""
    zstd = subprocess.Popen(["zstd", "-q", "-3", "-T0", "-c"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    openssl = subprocess.Popen(["openssl", "enc", *cipher_words(), "-salt", "-out", path], stdin=zstd.stdout)
    zstd.stdout.close()
    left = size
    while left:
        block = source.read(min(left, 1 << 20))
        if not block:
            break
        zstd.stdin.write(block)
        left -= len(block)
    zstd.stdin.close()
    if zstd.wait() or openssl.wait():
        fail(f"{os.path.basename(path)} could not be compressed and encrypted")
    return size - left


def stream(folder, reference, size, count):
    size, count = int(size), int(count)
    if not 0 < count <= 9999:
        fail(f"an image has 1 to 9999 pieces, and this one would have {count}")
    repository = reference.rsplit(":", 1)[0]
    key, image_id = seal_key(), secrets.token_hex(16)
    lines = ["format 1", f"id {image_id}", f"pieces {count}"]
    layers = []

    def push(name, media_type):
        path = os.path.join(folder, name)
        layers.append({"mediaType": media_type, **push_blob(repository, path),
                       "annotations": {"org.opencontainers.image.title": name}})
        os.remove(path)

    changed = "it changed while it was packed, and no manifest was pushed"
    for number in range(1, count + 1):
        name = f"piece-{number:04d}.bin"
        path = os.path.join(folder, name)
        if not pack_piece(sys.stdin.buffer, path, size):
            fail(f"the image ended before {name}: {changed}")
        lines.append(f"{name} {seal(key, path, image_id, number, count)}")
        push(name, "application/octet-stream")
        print(f"macos-vm: pushed {name} of {count}", flush=True)
    if sys.stdin.buffer.read(1):
        fail(f"the image is longer than its count of pieces: {changed}")
    with open(os.path.join(folder, "index.txt"), "w", encoding="ascii") as index:
        index.write("\n".join(lines) + "\n")
    push("index.txt", "text/plain")
    layers.insert(0, layers.pop())
    empty = os.path.join(folder, "config")
    with open(empty, "w", encoding="ascii") as file:
        file.write("{}")
    config = {"mediaType": "application/vnd.oci.empty.v1+json", **push_blob(repository, empty)}
    os.remove(empty)
    manifest = os.path.join(folder, "manifest.json")
    with open(manifest, "w", encoding="ascii") as file:
        json.dump({"schemaVersion": 2, "mediaType": MANIFEST, "artifactType": ARTIFACT,
                   "config": config, "layers": layers}, file, separators=(",", ":"))
    command = ["oras", "manifest", "push", "--media-type", MANIFEST, reference, manifest]
    if subprocess.run(command, stdout=subprocess.DEVNULL).returncode:
        fail("the manifest could not be pushed")


def fetch_layer(folder, repository, name, digest, limit):
    path = os.path.join(folder, name)
    for attempt in range(1, 4):
        if os.path.exists(path):
            os.remove(path)
        command = ["oras", "blob", "fetch", "--output", path, f"{repository}@{digest}"]
        try:
            done = subprocess.run(command, stdout=subprocess.DEVNULL, timeout=limit).returncode == 0
        except subprocess.TimeoutExpired:
            done = False
        if done and sha256_file(path) == digest:
            return path
        print(f"macos-vm: try {attempt} of {name} failed, or its bytes have another hash", file=sys.stderr, flush=True)
    fail(f"{name} could not be fetched with the hash the manifest gives")


def feed(folder, repository, manifest):
    layers = dict(read_layers(manifest))
    limit = float(os.environ.get("MACOS_VM_PIECE_LIMIT", "900"))
    fetch_layer(folder, repository, "index.txt", layers["index.txt"], limit)
    image_id, pieces = read_index(folder)
    if set(layers) != {"index.txt", *(name for name, _ in pieces)}:
        fail("the manifest and index.txt do not list the same pieces")
    key = seal_key()

    def ready(number):
        name, want = pieces[number - 1]
        path = fetch_layer(folder, repository, name, layers[name], limit)
        if not hmac.compare_digest(seal(key, path, image_id, number, len(pieces)).encode(), want.encode()):
            fail(f"the seal of {name} does not match: another key made it, or the piece was changed; it was not decrypted")
        return path

    with ThreadPoolExecutor(AHEAD) as pool:
        waiting = []
        for number in range(1, len(pieces) + 1):
            while len(waiting) < AHEAD and number + len(waiting) <= len(pieces):
                waiting.append(pool.submit(ready, number + len(waiting)))
            # A fetch or a seal that failed ends the script here, as its piece's turn comes.
            path = waiting.pop(0).result()
            openssl = subprocess.Popen(["openssl", "enc", "-d", *cipher_words(), "-in", path], stdout=subprocess.PIPE)
            zstd = subprocess.Popen(["zstd", "-q", "-d", "-c"], stdin=openssl.stdout)
            openssl.stdout.close()
            if zstd.wait() or openssl.wait():
                fail(f"{os.path.basename(path)} could not be decrypted and unpacked")
            os.remove(path)
            print(f"macos-vm: unpacked piece {number} of {len(pieces)}", file=sys.stderr, flush=True)


def print_layers(path):
    for name, digest in read_layers(path):
        print(name, digest)


def read_layers(path):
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
        yield name, digest
    if "index.txt" not in names:
        fail("the manifest is not the manifest of an image: it has no index.txt")


def main():
    command, target, *rest = sys.argv[1:]
    if command == "stream":
        stream(target, *rest)
    elif command == "feed":
        feed(target, *rest)
    elif command == "seal":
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
