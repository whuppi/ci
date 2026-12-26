"""Serves one page to a phone's browser and records what the browser asked for.

prove_page of page_lib.sh starts it. The page asks for /loaded from a script of
its own, so a /loaded in the record means that the browser fetched the page and
ran it, where a / alone means that it only fetched it.

Usage: page_server.py <requests file> <port file>

Each request is one line of <requests file>: the path, a tab and the user agent.
The port, which the system picks, is written to <port file> once the server
listens. It listens on this machine's own address alone, and runs until it is
ended.
"""

import os
import socketserver
import sys
from http.server import BaseHTTPRequestHandler

PAGE = b"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>page check</title></head>
<body><h1>page check</h1><script>new Image().src = "/loaded";</script></body></html>
"""


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        agent = self.headers.get("User-Agent", "no user agent")
        with open(sys.argv[1], "a") as requests:
            requests.write(self.path + "\t" + agent + "\n")
        body = PAGE if self.path == "/" else b""
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, format, *args):
        pass


# Not http.server's own server class: it looks up the machine's full name when it
# starts, which can take many seconds on a Mac. A thread for each connection, so
# one that a browser opens and leaves silent holds up no other.
class Server(socketserver.ThreadingMixIn, socketserver.TCPServer):
    daemon_threads = True


with Server(("127.0.0.1", 0), Handler) as server:
    # Renamed into place, so a reader never sees the file without its port.
    with open(sys.argv[2] + ".part", "w") as port:
        port.write(str(server.server_address[1]) + "\n")
    os.rename(sys.argv[2] + ".part", sys.argv[2])
    server.serve_forever()
