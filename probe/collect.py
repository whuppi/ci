"""The runner's side of the guest's recorder: appends each post to a file, with the time it came.

Usage: python3 collect.py <file> [port]
"""

import http.server
import sys
import time

out = sys.argv[1]
port = int(sys.argv[2]) if len(sys.argv) > 2 else 8765


class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        with open(out, "ab") as f:
            f.write(f"\n##### runner {time.strftime('%H:%M:%S', time.gmtime())}\n".encode() + body)
        self.send_response(204)
        self.end_headers()

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
