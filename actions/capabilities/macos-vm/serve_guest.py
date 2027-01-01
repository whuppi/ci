"""Serves <folder>/web to the guest while an image is built, and keeps what it posts.

It listens on 127.0.0.1:8000; the guest reaches it as 10.0.2.2:8000, qemu's name for
the host. A text posted to /<name> is printed with its time and replaces
<folder>/posts/<name>.

Usage: serve_guest.py <folder>
"""
import http.server
import os
import re
import sys
import time

FOLDER = os.path.abspath(sys.argv[1])


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args):
        super().__init__(*args, directory=os.path.join(FOLDER, "web"))

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        name = self.path.lstrip("/")
        if not re.fullmatch(r"[a-z]+", name):
            self.send_error(404)
            return
        print(time.strftime("%H:%M:%S"), self.path, body.decode("utf8", "replace")[-9000:], flush=True)
        target = os.path.join(FOLDER, "posts", name)
        with open(target + ".part", "wb") as out:
            out.write(body)
        os.replace(target + ".part", target)
        self.send_response(200)
        self.end_headers()

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", 8000), Handler).serve_forever()
