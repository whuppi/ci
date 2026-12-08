#!/usr/bin/env python3
"""Runs GitHub Actions jobs of one organization in throwaway macOS VMs on this Mac.

Each slot repeats: clone the runner image, boot the copy, register it with
GitHub as a just-in-time runner (one job, then GitHub forgets it), run that
job, delete the copy. Nothing of a job survives into the next one, and a job
never sees this Mac's files: the VM gets no shared folder, and Softnet lets it
reach the internet but not this Mac's local network.

While at least one slot waits for a job, a heartbeat writes the time into an
organization variable; workflows read it (the `resolve-runners` action) and
send the jobs of the hosted labels this machine stands in for here only while
it is fresh.

Commands: prepare, serve, off, status, clean. README.md beside this file says
what each needs and how to run them.
"""

from __future__ import annotations

import argparse
import json
import os
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

LABEL = "whuppi-vm"
LABELS = ["self-hosted", "macOS", "ARM64", LABEL]
IDLE_RECYCLE = 120
HEARTBEAT_SECONDS = 60
STATE = Path.home() / ".whuppi-mac-runner"
STOP_FILE = STATE / "stop"
PID_FILE = STATE / "serve.pid"
LOG_FILE = STATE / "runner.log"
VM_PREFIX = "whuppi-job-"
RUNNER_DIR = "/Users/admin/actions-runner"
BOOT_TIMEOUT = 300
SOFTNET_DIR = Path("/usr/local/whuppi/bin")
PRIVATE_RANGES = "10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,169.254.0.0/16,100.64.0.0/10"
# The VM's resolver is its gateway by default, which is this Mac and is blocked; the image uses these instead.
DNS_SERVERS = "1.1.1.1 8.8.8.8"

_log_lock = threading.Lock()


def log(message: str) -> None:
    line = f"{time.strftime('%Y-%m-%d %H:%M:%S')} {message}"
    with _log_lock:
        print(line, flush=True)
        STATE.mkdir(parents=True, exist_ok=True)
        with LOG_FILE.open("a") as f:
            f.write(line + "\n")


def run(*cmd: str, check: bool = True, timeout: float | None = None, quiet: bool = False) -> subprocess.CompletedProcess:
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    if check and proc.returncode != 0:
        raise RuntimeError(f"{' '.join(cmd[:4])}… exited {proc.returncode}: {proc.stderr.strip()[-400:]}")
    if not quiet and proc.returncode != 0:
        log(f"{' '.join(cmd[:4])}… exited {proc.returncode}")
    return proc


def gh(method: str, path: str, body: dict | None = None, check: bool = True) -> dict:
    """One GitHub API call through the gh CLI, which holds the token; the token never reaches a VM."""
    cmd = ["gh", "api", "-X", method, path, "-H", "Accept: application/vnd.github+json"]
    data = None
    if body is not None:
        cmd += ["--input", "-"]
        data = json.dumps(body)
    proc = subprocess.run(cmd, input=data, capture_output=True, text=True, timeout=60)
    if proc.returncode != 0:
        if check:
            raise RuntimeError(f"gh api {method} {path}: {proc.stderr.strip()[-300:]}")
        return {}
    return json.loads(proc.stdout) if proc.stdout.strip() else {}


def vm_exec(vm: str, script: str, timeout: float | None = None, check: bool = True) -> subprocess.CompletedProcess:
    """Runs a shell script inside a running VM through the Tart guest agent, as its `admin` user."""
    return run("tart", "exec", vm, "/bin/zsh", "-lc", script, timeout=timeout, check=check, quiet=True)


def wait_for_agent(vm: str) -> None:
    deadline = time.time() + BOOT_TIMEOUT
    while time.time() < deadline:
        try:
            if run("tart", "exec", vm, "true", check=False, timeout=20, quiet=True).returncode == 0:
                return
        except subprocess.TimeoutExpired:
            pass
        time.sleep(3)
    raise RuntimeError(f"{vm} did not answer within {BOOT_TIMEOUT} s")


def boot(vm: str, isolated: bool) -> subprocess.Popen:
    """Starts a VM without a window. Isolated: Softnet, internet only. Not isolated: the default NAT, for prepare."""
    cmd = ["tart", "run", "--no-graphics"]
    env = dict(os.environ)
    if isolated:
        if not (SOFTNET_DIR / "softnet").exists():
            raise RuntimeError(f"no {SOFTNET_DIR}/softnet: README.md, 'Softnet as root', says how to install it")
        # Tart starts the first `softnet` on PATH, and Softnet raises itself to root with sudo; the copy the
        # sudoers rule names is root-owned, so nothing a user can write ever runs as root.
        env["PATH"] = f"{SOFTNET_DIR}:{env.get('PATH', '')}"
        cmd.append("--net-softnet")
        # Softnet already refuses every address that is not globally routable, except its own gateway, which
        # is this Mac. Blocking the private ranges closes that too: a job reaches the internet and nothing here.
        cmd.append(f"--net-softnet-block={PRIVATE_RANGES}")
    cmd.append(vm)
    out = (STATE / f"{vm}.log").open("w")
    return subprocess.Popen(cmd, stdout=out, stderr=subprocess.STDOUT, env=env)


def destroy(vm: str, process: subprocess.Popen | None = None) -> None:
    run("tart", "stop", vm, "--timeout", "20", check=False, quiet=True)
    if process is not None:
        try:
            process.wait(timeout=30)
        except subprocess.TimeoutExpired:
            process.kill()
    run("tart", "delete", vm, check=False, quiet=True)
    (STATE / f"{vm}.log").unlink(missing_ok=True)


def local_vms() -> list[str]:
    proc = run("tart", "list", "--source", "local", "--format", "json", check=False)
    try:
        return [v["Name"] for v in json.loads(proc.stdout or "[]")]
    except (json.JSONDecodeError, KeyError):
        return []


def group_id(org: str) -> int:
    groups = gh("GET", f"/orgs/{org}/actions/runner-groups")["runner_groups"]
    return next(g["id"] for g in groups if g["default"])


# --------------------------------------------------------------------------- prepare


def cmd_prepare(args: argparse.Namespace) -> None:
    """Builds the runner image from a base image: the base plus the Actions runner program."""
    if args.image in local_vms():
        if not args.replace:
            sys.exit(f"{args.image} exists; pass --replace to build it again")
        run("tart", "delete", args.image)
    if args.base not in local_vms():
        sys.exit(f"no local VM named {args.base}: `tart clone <registry image> {args.base}` first (README.md)")
    release = gh("GET", "/repos/actions/runner/releases/latest")
    version = release["tag_name"].lstrip("v")
    asset = f"actions-runner-osx-arm64-{version}.tar.gz"
    url = next(a["browser_download_url"] for a in release["assets"] if a["name"] == asset)
    digest = next((a.get("digest") or "" for a in release["assets"] if a["name"] == asset), "")
    if not digest.startswith("sha256:"):
        sys.exit(f"the release lists no sha256 digest for {asset}; refusing to install an unverified runner")
    sha = digest.split(":", 1)[1]
    log(f"prepare: {args.image} from {args.base}, runner {version}")
    run("tart", "clone", args.base, args.image)
    process = boot(args.image, isolated=False)
    try:
        wait_for_agent(args.image)
        vm_exec(
            args.image,
            f"set -e; rm -rf {RUNNER_DIR}; mkdir -p {RUNNER_DIR}; cd {RUNNER_DIR}; "
            f"curl -fsSL -o runner.tar.gz '{url}'; "
            f"echo '{sha}  runner.tar.gz' | shasum -a 256 -c -; "
            "tar xzf runner.tar.gz; rm runner.tar.gz; ./bin/Runner.Listener --version",
            timeout=900,
        )
        vm_exec(
            args.image,
            "set -e; networksetup -listallnetworkservices | tail -n +2 | while read -r service; do "
            f"sudo networksetup -setdnsservers \"$service\" {DNS_SERVERS}; done; scutil --dns | grep nameserver | head -2",
            timeout=60,
        )
        vm_exec(args.image, "sudo shutdown -h now", check=False, timeout=30)
        try:
            process.wait(timeout=120)
        except subprocess.TimeoutExpired:
            run("tart", "stop", args.image, check=False)
    except BaseException:
        destroy(args.image, process)
        raise
    (STATE / f"{args.image}.log").unlink(missing_ok=True)
    (STATE / "image.json").write_text(json.dumps({"image": args.image, "base": args.base, "runner": version}))
    log(f"prepare: {args.image} ready, runner {version}")


# --------------------------------------------------------------------------- serve


class Slot(threading.Thread):
    """One VM at a time, with one or more runners in it. Each runner takes one job. The VM is deleted when every
    runner has run its job, or when some have and the rest sat idle for IDLE_RECYCLE seconds; then a fresh one starts."""

    def __init__(self, index: int, args: argparse.Namespace, group: int, stop: threading.Event) -> None:
        super().__init__(daemon=True, name=f"slot-{index}")
        self.index = index
        self.args = args
        self.group = group
        self.stop = stop
        self.vm: str | None = None
        self.runner_ids: list[int] = []
        self.ready = False
        self.failures = 0

    def run(self) -> None:
        """One VM after another until asked to stop; a failed round waits and tries again, five at most."""
        while not self.stop.is_set():
            try:
                self.one_vm()
                self.failures = 0
            except (RuntimeError, OSError, subprocess.SubprocessError, KeyError, ValueError) as exc:
                self.failures += 1
                log(f"slot {self.index}: {exc}")
                if self.failures >= 5:
                    log(f"slot {self.index}: five failures in a row, giving up")
                    return
                self.stop.wait(min(300, 20 * self.failures))

    def one_vm(self) -> None:
        name = f"{VM_PREFIX}{self.index}-{int(time.time())}"
        org = self.args.org
        seats = self.args.runners_per_vm
        process = None
        self.vm = name
        try:
            configs = []
            for seat in range(seats):
                jit = gh(
                    "POST",
                    f"/orgs/{org}/actions/runners/generate-jitconfig",
                    {"name": f"{name}-{seat}", "runner_group_id": self.group, "labels": LABELS, "work_folder": "_work"},
                )
                self.runner_ids.append(jit["runner"]["id"])
                configs.append(jit["encoded_jit_config"])
            run("tart", "clone", self.args.image, name)
            run("tart", "set", name, "--cpu", str(self.args.cpu), "--memory", str(self.args.memory_mb))
            process = boot(name, isolated=True)
            wait_for_agent(name)
            # Each runner works in a folder of its own: a copy-on-write clone of the image's, made in the VM.
            for seat in range(1, seats):
                vm_exec(name, f"cp -Rc {RUNNER_DIR} {RUNNER_DIR}-{seat}", timeout=120)
            done = [False] * seats

            def seat_run(seat: int) -> None:
                folder = RUNNER_DIR if seat == 0 else f"{RUNNER_DIR}-{seat}"
                # One job, then the runner exits by itself. The config is single-use and only ever reaches the VM.
                result = vm_exec(name, f"cd {folder} && ./run.sh --jitconfig '{configs[seat]}'", check=False)
                done[seat] = True
                tail = (result.stdout or "").strip().splitlines()[-2:]
                log(f"slot {self.index}: {name}-{seat} done ({result.returncode}): {' | '.join(tail)[-200:]}")

            threads = [threading.Thread(target=seat_run, args=(seat,), daemon=True) for seat in range(seats)]
            for thread in threads:
                thread.start()
            self.ready = True
            log(f"slot {self.index}: {name} waits for jobs, {seats} runner(s)")
            idle_since: float | None = None
            while not all(done) and process.poll() is None:
                time.sleep(5)
                if any(done) and self.busy_count() == 0:
                    idle_since = idle_since or time.time()
                    if time.time() - idle_since >= IDLE_RECYCLE:
                        log(f"slot {self.index}: {name} used and idle, starting a fresh VM")
                        break
                else:
                    idle_since = None
        finally:
            self.ready = False
            destroy(name, process)
            # A runner that never took a job is still registered; one that ran is already gone (404).
            for runner_id in self.runner_ids:
                gh("DELETE", f"/orgs/{org}/actions/runners/{runner_id}", check=False)
            self.runner_ids = []
            self.vm = None

    def _runners(self) -> list[dict]:
        found = [gh("GET", f"/orgs/{self.args.org}/actions/runners/{i}", check=False) for i in list(self.runner_ids)]
        return [r for r in found if r]

    def busy_count(self) -> int:
        return sum(1 for r in self._runners() if r.get("busy"))

    def free_count(self) -> int:
        """Runners of this slot that are online and have no job: what a new run could start on right now."""
        if not self.ready:
            return 0
        return sum(1 for r in self._runners() if r.get("status") == "online" and not r.get("busy"))


def heartbeat(args: argparse.Namespace, slots: list[Slot], stop: threading.Event) -> None:
    """While a runner is free, writes this machine's heartbeat into its organization variable; `resolve-runners`
    reads it. Nothing is written while every runner is busy, so the heartbeat goes stale and new runs go elsewhere."""
    while not stop.is_set():
        if any(slot.free_count() for slot in slots):
            set_variable(args, int(time.time()))
        stop.wait(HEARTBEAT_SECONDS)


def variable_name(args: argparse.Namespace) -> str:
    return "OWN_RUNNER_" + "".join(c if c.isalnum() else "_" for c in args.name).upper()


def set_variable(args: argparse.Namespace, seen: int) -> None:
    """The heartbeat: when this machine last had a free runner (0: off), its runs-on labels, and the hosted
    labels it stands in for."""
    value = json.dumps({"seen": seen, "labels": LABELS, "for": args.stands_in_for})
    path = f"/orgs/{args.org}/actions/variables/{variable_name(args)}"
    if gh("GET", path, check=False):
        gh("PATCH", path, {"value": value}, check=False)
    else:
        gh("POST", f"/orgs/{args.org}/actions/variables", {"name": variable_name(args), "value": value, "visibility": "all"})


def cmd_serve(args: argparse.Namespace) -> None:
    """Serves jobs until `off` is asked: then no new VM starts, waiting ones go, running jobs finish."""
    STATE.mkdir(parents=True, exist_ok=True)
    if args.image not in local_vms():
        sys.exit(f"no runner image {args.image}: run `prepare` first")
    if PID_FILE.exists() and _alive(int(PID_FILE.read_text() or 0)):
        sys.exit(f"already serving (pid {PID_FILE.read_text()})")
    PID_FILE.write_text(str(os.getpid()))
    STOP_FILE.unlink(missing_ok=True)
    cmd_clean(args, quiet=True)
    stop = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: STOP_FILE.touch())
    signal.signal(signal.SIGINT, lambda *_: STOP_FILE.touch())
    awake = subprocess.Popen(["caffeinate", "-i", "-w", str(os.getpid())])
    group = group_id(args.org)
    slots = [Slot(i, args, group, stop) for i in range(args.slots)]
    for slot in slots:
        slot.start()
        time.sleep(5)
    beat = threading.Thread(target=heartbeat, args=(args, slots, stop), daemon=True)
    beat.start()
    log(f"serve: {args.slots} VM(s) with {args.runners_per_vm} runner(s) each, {args.cpu} CPU and {args.memory_mb} MB per VM, image {args.image}")
    try:
        while not STOP_FILE.exists() and any(s.is_alive() for s in slots):
            time.sleep(2)
        log("serve: stopping; no new VM starts, running jobs finish")
        stop.set()
        set_variable(args, 0)
        # GitHub may hand a job to a waiting runner in this very second; give it a moment, then let go of
        # every runner that is still idle. A busy one keeps its VM until its job ends.
        time.sleep(15)
        for slot in slots:
            if slot.vm and slot.busy_count() == 0:
                run("tart", "stop", slot.vm, check=False, quiet=True)
        for slot in slots:
            slot.join()
    finally:
        set_variable(args, 0)
        awake.terminate()
        PID_FILE.unlink(missing_ok=True)
        STOP_FILE.unlink(missing_ok=True)
        log("serve: stopped")


def _alive(pid: int) -> bool:
    if pid <= 0:
        return False
    try:
        os.kill(pid, 0)
    except OSError:
        return False
    return True


# --------------------------------------------------------------------------- off, status, clean


def cmd_off(args: argparse.Namespace) -> None:
    if not PID_FILE.exists() or not _alive(int(PID_FILE.read_text() or 0)):
        set_variable(args, 0)
        print("not serving")
        return
    STOP_FILE.touch()
    print("asked to stop: no new job is taken; a running job finishes first (see `status`)")


def cmd_status(args: argparse.Namespace) -> None:
    serving = PID_FILE.exists() and _alive(int(PID_FILE.read_text() or 0))
    print(f"serving: {'yes, pid ' + PID_FILE.read_text() if serving else 'no'}")
    raw = gh("GET", f"/orgs/{args.org}/actions/variables/{variable_name(args)}", check=False).get("value", "")
    try:
        beat = json.loads(raw) if raw else {}
    except json.JSONDecodeError:
        beat = {}
    seen = beat.get("seen", 0) if isinstance(beat, dict) else 0
    print(f"heartbeat ({variable_name(args)}): {'never or off' if not seen else str(int(time.time()) - seen) + ' s ago'}")
    for runner in gh("GET", f"/orgs/{args.org}/actions/runners", check=False).get("runners", []):
        print(f"runner {runner['name']}: {runner['status']}, {'busy' if runner['busy'] else 'idle'}")
    for vm in local_vms():
        print(f"vm {vm}")
    image = STATE / "image.json"
    if image.exists():
        print(f"image: {image.read_text()}")


def cmd_clean(args: argparse.Namespace, quiet: bool = False) -> None:
    """Removes job VMs and runner registrations a crashed serve left behind. Never touches an image."""
    if not quiet and PID_FILE.exists() and _alive(int(PID_FILE.read_text() or 0)):
        sys.exit("serving: `off` first")
    for vm in local_vms():
        if vm.startswith(VM_PREFIX):
            destroy(vm)
            log(f"clean: removed VM {vm}")
    for runner in gh("GET", f"/orgs/{args.org}/actions/runners", check=False).get("runners", []):
        if runner["name"].startswith(VM_PREFIX) and not runner["busy"]:
            gh("DELETE", f"/orgs/{args.org}/actions/runners/{runner['id']}", check=False)
            log(f"clean: removed runner {runner['name']}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--org", default=os.environ.get("MAC_RUNNER_ORG", "whuppi"))
    parser.add_argument("--image", default="whuppi-runner", help="the local Tart VM that job VMs are cloned from")
    parser.add_argument("--name", default="mac", help="this machine's name; its heartbeat variable is OWN_RUNNER_<NAME>")
    parser.add_argument(
        "--stands-in-for",
        nargs="+",
        default=["macos-15"],
        metavar="LABEL",
        help="the hosted labels this machine's runners replace, named exactly; an arm64 Mac never names an Intel label",
    )
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("prepare", help="build the runner image from a base image")
    p.add_argument("--base", default="whuppi-base")
    p.add_argument("--replace", action="store_true")
    p.set_defaults(func=cmd_prepare)
    p = sub.add_parser("serve", help="take jobs until `off`")
    p.add_argument("--slots", type=int, default=2, choices=[1, 2], help="VMs at once; macOS allows two")
    p.add_argument("--runners-per-vm", type=int, default=1, help="runners sharing one VM; their jobs share its disk and CPU")
    p.add_argument("--cpu", type=int, default=5)
    p.add_argument("--memory-mb", type=int, default=12288)
    p.set_defaults(func=cmd_serve)
    sub.add_parser("off", help="stop taking jobs; running jobs finish").set_defaults(func=cmd_off)
    sub.add_parser("status", help="what runs now").set_defaults(func=cmd_status)
    sub.add_parser("clean", help="remove leftovers of a crashed serve").set_defaults(func=cmd_clean)
    args = parser.parse_args()
    STATE.mkdir(parents=True, exist_ok=True)
    args.func(args)


if __name__ == "__main__":
    main()
