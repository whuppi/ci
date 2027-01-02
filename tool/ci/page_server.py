"""Serves one page to a phone's browser and records what the browser asked for.

prove_page of page_lib.sh starts it. The page asks for /loaded from a script of
its own, so a /loaded in the record means that the browser fetched the page and
ran it, where a / alone means that it only fetched it. After each second the
page asks for /frames/<second>/<count>, the animation frames it had in it, and
the server adds a line /drawn to the record after five seconds in a row that
each had a frame and had 30 together.

A page that something covers can still load, run its timers and be told that it
is visible, and get no more frames. Firefox for Android behind its welcome screen
did that on two boots of an emulator in five: 2 to 4 frames in the first second
and none after it, at every start of that boot. A page that is drawn had 60 in
each second there, and 11 in its slowest. 30 in five seconds is far from both, and a slow
phone reaches it too. Five seconds in a row, because a busy phone can draw the
page for a moment before the screen comes that covers it.

The judgement is here and not in the page, so a test can give the counts.

Usage: page_server.py <requests file> <port file>

Each request is one line of <requests file>: the path, a tab and the user agent.
The port, PAGE_PORT or one the system picks, is written to <port file> once the
server listens. It listens on this machine's own address alone, and runs until it is
ended.
"""

import os
import socketserver
import re
import sys
import threading
from http.server import BaseHTTPRequestHandler

PAGE = b"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>page check</title></head>
<body><h1>page check</h1><script>
new Image().src = "/loaded";
var frames = 0, second = 0;
function frame() { frames++; requestAnimationFrame(frame); }
requestAnimationFrame(frame);
setInterval(function () { new Image().src = "/frames/" + ++second + "/" + frames; frames = 0; }, 1000);
</script></body></html>
"""


# The frames of each second by its number, since two requests of a phone can
# arrive in the other order.
seconds = {}
lock = threading.Lock()


def drawn(last):
    """Whether five seconds in a row, <last> among them, had their frames."""
    for first in range(last - 4, last + 1):
        counts = [seconds.get(second, 0) for second in range(first, first + 5)]
        if min(counts) > 0 and sum(counts) >= 30:
            return True
    return False


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        agent = self.headers.get("User-Agent", "no user agent")
        frames = re.fullmatch(r"/frames/(\d+)/(\d+)", self.path)
        with lock, open(sys.argv[1], "a") as requests:
            requests.write(self.path + "\t" + agent + "\n")
            if frames:
                seconds[int(frames.group(1))] = int(frames.group(2))
                if drawn(int(frames.group(1))):
                    requests.write("/drawn\t" + agent + "\n")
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
    # A fixed PAGE_PORT is taken again by the report's page, just after the proof's.
    allow_reuse_address = True


with Server(("127.0.0.1", int(os.environ.get("PAGE_PORT") or 0)), Handler) as server:
    # Renamed into place, so a reader never sees the file without its port.
    with open(sys.argv[2] + ".part", "w") as port:
        port.write(str(server.server_address[1]) + "\n")
    os.rename(sys.argv[2] + ".part", sys.argv[2])
    server.serve_forever()
