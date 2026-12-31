"""Types a text and the return key into a virtual machine through qemu's monitor.

Usage: type_keys.py <monitor socket> <text>
"""
import socket
import sys
import time

NAMES = {
    " ": "spc", "/": "slash", ".": "dot", "-": "minus",
    ":": "shift-semicolon", "|": "shift-backslash", "\n": "ret",
}


def key(char):
    if char in NAMES:
        return NAMES[char]
    if char.isascii() and (char.isdigit() or char.islower()):
        return char
    raise SystemExit(f"type_keys: no key is known for {char!r}")


def main():
    path, text = sys.argv[1:]
    keys = [key(char) for char in text + "\n"]
    with socket.socket(socket.AF_UNIX) as monitor:
        monitor.connect(path)
        for name in keys:
            monitor.sendall(f"sendkey {name}\n".encode())
            time.sleep(0.15)
        time.sleep(1)


main()
