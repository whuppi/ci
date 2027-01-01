#!/usr/bin/env bash
# Tests: safari_launch.c
# Proves offline what a test program needs from the launcher it starts in safaridriver's
# place: a port that is open at once, a first connection that is held until the driver
# answers, bytes that pass unchanged, and a driver that never outlives its launcher. The
# driver is a stub that listens late, never, or dies.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'pkill -f "$dir/stub.py" 2> /dev/null || true; rm -rf "${dir:?}"' EXIT

cat > "$dir/stub.py" <<'PYTHON'
#!/usr/bin/env python3
# safaridriver's stub: STUB_MODE serve, never or die; STUB_DELAY seconds before it
# listens; its process number goes to STUB_PIDS. It answers a POST with the body it got.
import http.server, os, sys, time

with open(os.environ["STUB_PIDS"], "a") as log:
    log.write(f"{os.getpid()}\n")
mode = os.environ.get("STUB_MODE", "serve")
time.sleep(float(os.environ.get("STUB_DELAY", "0")))
if mode == "die":
    sys.stderr.write("stub: remote automation is not allowed\n")
    sys.exit(3)
if mode == "never":
    time.sleep(600)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *words):
        pass


port = int(sys.argv[sys.argv.index("--port") + 1])
http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
PYTHON
chmod +x "$dir/stub.py"

cat > "$dir/cases.py" <<'PYTHON'
import http.client, os, signal, socket, subprocess, sys, time

LAUNCHER, DIR = sys.argv[1], sys.argv[2]
PIDS = os.path.join(DIR, "pids")
OPEN_WITHIN = 1.4  # package:test gives a driver this long before it gives the run up


def fail(text):
    print(f"FAIL: {text}", file=sys.stderr)
    sys.exit(1)


def ok(text):
    print(f"ok: {text}", flush=True)


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    state = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True).stdout
    return not state.strip().startswith("Z")


def drivers():
    try:
        with open(PIDS) as f:
            return [int(line) for line in f]
    except FileNotFoundError:
        return []


def gone(pids, within, what):
    end = time.monotonic() + within
    while any(alive(p) for p in pids):
        if time.monotonic() > end:
            fail(f"{what}: a driver outlived its launcher")
        time.sleep(0.05)


class Launcher:
    def __init__(self, **words):
        self.port = free_port()
        self.said = os.path.join(DIR, f"said-{self.port}")
        if os.path.exists(PIDS):
            os.remove(PIDS)
        env = dict(os.environ, SAFARI_REAL_DRIVER=os.path.join(DIR, "stub.py"), STUB_PIDS=PIDS,
                   SAFARI_LAUNCH_LIMIT="60")
        env.update(words)
        with open(self.said, "w") as said:
            self.began = time.monotonic()
            self.child = subprocess.Popen([LAUNCHER, "--port", str(self.port)], env=env,
                                          stdin=subprocess.DEVNULL, stdout=said, stderr=said)

    def words(self):
        with open(self.said) as f:
            return f.read()

    def connect(self, what):
        while True:
            try:
                socket.create_connection(("127.0.0.1", self.port), timeout=1).close()
                break
            except OSError:
                if self.child.poll() is not None:
                    fail(f"{what}: the launcher ended before it listened: {self.words()}")
                if time.monotonic() - self.began > OPEN_WITHIN:
                    fail(f"{what}: the port was not open {OPEN_WITHIN} s after the start")
                time.sleep(0.01)
        return http.client.HTTPConnection("127.0.0.1", self.port, timeout=60)

    def end(self, what):
        pids = drivers()
        self.child.terminate()
        try:
            self.child.wait(5)
        except subprocess.TimeoutExpired:
            self.child.kill()
            fail(f"{what}: the launcher did not end when it was ended")
        gone(pids, 3, what)


def post(connection, body):
    connection.request("POST", "/session", body, {"Content-Type": "application/json"})
    return connection.getresponse().read()


late = Launcher(STUB_DELAY="20")
connection = late.connect("a late driver")
body = os.urandom(300_000)
if post(connection, body) != body:
    fail("a late driver: the first connection's bytes came back changed")
waited = time.monotonic() - late.began
if waited < 19:
    fail(f"a late driver: answered after {waited:.0f} s, before the stub listened")
ok(f"a driver that listens after 20 s: the port is open at once and the first request is answered after {waited:.0f} s")
for size in (500_000, 10):
    body = os.urandom(size)
    if post(connection, body) != body:
        fail(f"{size} bytes on the held connection came back changed")
other = http.client.HTTPConnection("127.0.0.1", late.port, timeout=60)
body = os.urandom(400_000)
if post(other, body) != body:
    fail("a second connection's bytes came back changed")
ok("hundreds of kilobytes pass unchanged each way, on the first connection and on a second one")
late.end("after requests")
ok("a launcher that is ended ends its driver")

early = Launcher(STUB_DELAY="20")
early.connect("ended while it waits")
time.sleep(0.5)
if not drivers():
    fail("ended while it waits: no driver was started")
early.end("ended while it waits")
ok("a launcher that is ended while it still waits ends its driver too")

never = Launcher(STUB_MODE="never", SAFARI_LAUNCH_LIMIT="3")
connection = never.connect("a driver that never listens")
try:
    post(connection, b"{}")
    fail("a driver that never listens gave an answer")
except (OSError, http.client.HTTPException):
    pass
try:
    code = never.child.wait(10)
except subprocess.TimeoutExpired:
    fail("a driver that never listens: the launcher still waits past its limit")
if code == 0:
    fail("a driver that never listens: the launcher ended with 0")
if "3 s" not in never.words() or "listen" not in never.words():
    fail(f"a driver that never listens: the end does not say what was waited for: {never.words()!r}")
gone(drivers(), 3, "a driver that never listens")
ok("a driver that never listens is red at the limit, which says what was waited for, and is ended")

died = Launcher(STUB_MODE="die", STUB_DELAY="1")
connection = died.connect("a driver that dies")
try:
    post(connection, b"{}")
    fail("a driver that dies gave an answer")
except (OSError, http.client.HTTPException):
    pass
try:
    code = died.child.wait(10)
except subprocess.TimeoutExpired:
    fail("a driver that dies: the launcher did not end with it")
if code != 3:
    fail(f"a driver that dies with 3: the launcher ended with {code}")
if "remote automation is not allowed" not in died.words():
    fail(f"a driver that dies: its words are lost: {died.words()!r}")
ok("a driver that dies ends the launcher with its exit code and its words")

for number in (1, 2):
    session = Launcher()
    body = f'{{"session": {number}}}'.encode()
    if post(session.connect(f"session {number}"), body) != body:
        fail(f"session {number} came back changed")
    session.end(f"session {number}")
ok("two sessions after each other, each with a driver of its own")
PYTHON

cc -O2 -Wall -Wextra -Werror -o "$dir/safari_launch" "$here/safari_launch.c"
python3 "$dir/cases.py" "$dir/safari_launch" "$dir"
echo "safari_launch_test: all cases pass"
