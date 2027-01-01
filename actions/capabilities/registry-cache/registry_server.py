"""A container registry on this machine, for the check of the registry-cache capability.

It keeps what it is given in memory and answers the calls that a push and a pull of one
artifact make: the version, blobs (HEAD, GET, and an upload in one piece), and manifests by tag
and by digest. It asks for no credential and checks each upload against its digest. oras speaks
plain HTTP to a registry on localhost.

Usage: registry_server.py <port file>

The port, which the system picks, is written to <port file> once the server listens. It listens
on this machine's own address alone, and runs until it is ended.
"""

import hashlib
import os
import re
import sys
import threading
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

blobs = {}
manifests = {}
lock = threading.Lock()


def digest_of(data):
    return "sha256:" + hashlib.sha256(data).hexdigest()


class Registry(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def answer(self, status, body=b"", headers=None):
        self.send_response(status)
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def refuse(self, code):
        body = b'{"errors":[{"code":"%s","message":"not found"}]}' % code
        self.answer(404, body, {"Content-Type": "application/json"})

    def body(self):
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def do_GET(self):
        path = urlsplit(self.path).path
        if path == "/v2/":
            return self.answer(200)
        found = re.fullmatch(r"/v2/(.+)/blobs/(sha256:[0-9a-f]{64})", path)
        if found:
            data = blobs.get(found[2])
            if data is None:
                return self.refuse(b"BLOB_UNKNOWN")
            return self.answer(200, data, {"Content-Type": "application/octet-stream", "Docker-Content-Digest": found[2]})
        found = re.fullmatch(r"/v2/(.+)/manifests/([^/]+)", path)
        if found:
            held = manifests.get((found[1], found[2]))
            if held is None:
                return self.refuse(b"MANIFEST_UNKNOWN")
            kind, data = held
            return self.answer(200, data, {"Content-Type": kind, "Docker-Content-Digest": digest_of(data)})
        return self.refuse(b"NAME_UNKNOWN")

    do_HEAD = do_GET

    def do_POST(self):
        self.body()
        found = re.fullmatch(r"/v2/(.+)/blobs/uploads/", urlsplit(self.path).path)
        if not found:
            return self.refuse(b"NAME_UNKNOWN")
        return self.answer(202, headers={"Location": "/v2/%s/blobs/uploads/%s" % (found[1], uuid.uuid4())})

    def do_PUT(self):
        parts = urlsplit(self.path)
        data = self.body()
        found = re.fullmatch(r"/v2/(.+)/blobs/uploads/[^/]+", parts.path)
        if found:
            named = parse_qs(parts.query).get("digest", [""])[0]
            if named != digest_of(data):
                return self.answer(400, b'{"errors":[{"code":"DIGEST_INVALID"}]}')
            with lock:
                blobs[named] = data
            return self.answer(201, headers={"Location": "/v2/%s/blobs/%s" % (found[1], named), "Docker-Content-Digest": named})
        found = re.fullmatch(r"/v2/(.+)/manifests/([^/]+)", parts.path)
        if found:
            named = digest_of(data)
            held = (self.headers.get("Content-Type", ""), data)
            with lock:
                manifests[(found[1], named)] = held
                manifests[(found[1], found[2])] = held
            return self.answer(201, headers={"Location": "/v2/%s/manifests/%s" % (found[1], named), "Docker-Content-Digest": named})
        return self.refuse(b"NAME_UNKNOWN")


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", 0), Registry)
    # Written beside and renamed, so a reader never sees half a number.
    with open(sys.argv[1] + ".part", "w") as port:
        port.write(str(server.server_address[1]))
    os.replace(sys.argv[1] + ".part", sys.argv[1])
    server.serve_forever()
