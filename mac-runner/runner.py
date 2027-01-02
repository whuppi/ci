#!/usr/bin/env python3
"""Runs GitHub Actions jobs of one organization in throwaway macOS VMs on this Mac.

No VM exists while no job waits. `serve` asks GitHub for queued jobs that carry
this machine's label; for them a slot clones the runner image, boots the copy,
registers it with GitHub as a just-in-time runner (one job, then GitHub forgets
it), runs that job and deletes the copy. Nothing of a job survives into the
next one, and a job never sees this Mac's files: the VM gets no shared folder,
and Softnet lets it reach the internet but not this Mac's local network.

The heartbeat is an organization variable that `serve` writes only while a slot
is free and the host has memory and CPU room for a VM; workflows read it (the
`actions/plan` action) and send the jobs of the hosted labels this machine
stands in for here only while it is fresh.

Commands: prepare, serve, off, status, clean. README.md beside this file says
what each needs and how to run them.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import signal
import subprocess
import sys
import threading
import time
from collections.abc import Callable
from pathlib import Path

LABEL = "mac-vm"
LABELS = ["self-hosted", "macOS", "ARM64", LABEL]
IDLE_RECYCLE = 120
HEARTBEAT_SECONDS = 60
# A queued job waits at most this long before its VM starts to boot.
POLL_SECONDS = 20
# A repository with no active run is asked less often; GitHub's rate limit is shared by every call here.
COLD_SECONDS = 60
DISCOVER_SECONDS = 120
ACTIVE_RUN = {"queued", "in_progress", "requested", "waiting", "pending"}
STATE = Path.home() / ".mac-runner"
STOP_FILE = STATE / "stop"
PID_FILE = STATE / "serve.pid"
LOG_FILE = STATE / "runner.log"
VM_PREFIX = "mac-job-"
# The user of the macOS VM image the runner clones, not a person's Mac.
RUNNER_DIR = "/Users/admin/actions-runner"
BOOT_TIMEOUT = 300
SOFTNET_DIR = Path("/usr/local/mac-runner/bin")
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


def gh(method: str, path: str, body: dict | None = None, check: bool = True) -> dict | list:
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


def job_command(folder: str, config: str) -> str:
    """The command that runs one job in the VM. CI_THROWAWAY tells ci's actions that
    the VM is deleted after the job; they refuse a runner that does not say so."""
    return f"cd {folder} && CI_THROWAWAY=true ./run.sh --jitconfig '{config}'"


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


# --------------------------------------------------------------------------- room and demand


def room_for_vm(
    free_percent: int,
    pressure_level: int,
    total_mb: int,
    load1: float,
    ncpu: int,
    vm_memory_mb: int,
    vm_cpu: int,
    keep_free_percent: int,
) -> tuple[bool, str]:
    """Whether the host can take one more VM without starving it; the reason when it cannot."""
    if pressure_level != 1:
        return False, f"memory pressure level {pressure_level}"
    # Whole numbers on both sides, so a host exactly at the floor is not turned away by float rounding.
    if (free_percent - keep_free_percent) * total_mb < vm_memory_mb * 100:
        free_mb = free_percent * total_mb // 100
        keep_mb = keep_free_percent * total_mb // 100
        return False, f"memory: {free_mb} MB free, a VM takes {vm_memory_mb} and {keep_mb} stay free"
    if load1 + vm_cpu > ncpu:
        return False, f"cpu: load {load1:.1f} plus {vm_cpu} over {ncpu} cores"
    return True, "room"


def wanted_jobs(jobs: list[dict]) -> int:
    """Queued jobs of one workflow run that ask for this machine's label."""
    return sum(1 for j in jobs if j.get("status") == "queued" and LABEL in (j.get("labels") or []))


def vms_to_start(wanted: int, free_runners: int, idle_slots: int, seats: int) -> int:
    return max(0, min(idle_slots, math.ceil((wanted - free_runners) / seats)))


def may_delete(done: list[bool], free_runners: int, wanted: int) -> bool:
    """Whether a VM may go. Only on evidence: every runner that has not run a job is seen online and idle (a failed
    call to GitHub shows none, and proves nothing), and either a job has run here or none is queued."""
    waiting = done.count(False)
    return waiting > 0 and free_runners == waiting and (any(done) or wanted == 0)


def active_run_ids(runs: list[dict]) -> list[int]:
    return [r["id"] for r in runs if r.get("status") in ACTIVE_RUN]


def repos_with_open_prs(issues: list[dict]) -> list[str]:
    """The distinct repositories of an organization's open issues that are pull requests, in first-seen order."""
    names: list[str] = []
    for issue in issues:
        if "pull_request" in issue and issue["repository"]["name"] not in names:
            names.append(issue["repository"]["name"])
    return names


def _sysctl(name: str) -> int:
    return int(run("sysctl", "-n", name, quiet=True).stdout.strip())


def host_room(args: argparse.Namespace) -> tuple[bool, str]:
    """Reads the kernel's own memory figures and the load, and asks `room_for_vm`."""
    try:
        free_percent = _sysctl("kern.memorystatus_level")
        pressure = _sysctl("kern.memorystatus_vm_pressure_level")
        total_mb = _sysctl("hw.memsize") // (1024 * 1024)
        ncpu = _sysctl("hw.ncpu")
        load1 = os.getloadavg()[0]
    except (RuntimeError, OSError, ValueError, subprocess.SubprocessError):
        return False, "cannot read the host's memory state"
    return room_for_vm(free_percent, pressure, total_mb, load1, ncpu, args.memory_mb, args.cpu, args.keep_free_percent)


class Demand:
    """Counts the queued jobs that ask for this machine. Repositories with an open pull request, and the watched
    ones, are asked about their active runs; a repository with an active run is asked again soon, any other rarely."""

    def __init__(self, args: argparse.Namespace) -> None:
        self.args = args
        self.repos: dict[str, float] = {}
        self.hot: set[str] = set()
        self.counts: dict[str, int] = {}
        self.next_discover = 0.0
        self.last = 0

    def discover(self) -> None:
        now = time.time()
        if now < self.next_discover:
            return
        self.next_discover = now + DISCOVER_SECONDS
        answer = gh("GET", f"/orgs/{self.args.org}/issues?filter=all&state=open&sort=updated&per_page=100", check=False)
        if not isinstance(answer, list):
            return
        names = set(repos_with_open_prs(answer)) | set(self.args.watch)
        self.repos = {name: self.repos.get(name, 0.0) for name in self.repos if name in names or name in self.hot}
        for name in names:
            self.repos.setdefault(name, 0.0)
        self.counts = {name: n for name, n in self.counts.items() if name in self.repos}

    def count(self) -> int:
        self.discover()
        org = self.args.org
        for repo in list(self.repos):
            if time.time() < self.repos[repo]:
                continue
            runs = gh("GET", f"/repos/{org}/{repo}/actions/runs?per_page=30", check=False)
            if not isinstance(runs, dict) or "workflow_runs" not in runs:
                # No answer is not "no job": the last count stands and the repository is asked again soon.
                self.repos[repo] = time.time() + POLL_SECONDS
                continue
            ids = active_run_ids(runs["workflow_runs"])
            total = 0
            answered = True
            for run_id in ids:
                jobs = gh("GET", f"/repos/{org}/{repo}/actions/runs/{run_id}/jobs?filter=latest&per_page=100", check=False)
                if not isinstance(jobs, dict) or "jobs" not in jobs:
                    answered = False
                    break
                total += wanted_jobs(jobs["jobs"])
            if answered:
                self.counts[repo] = total
            if ids:
                self.hot.add(repo)
                self.repos[repo] = time.time() + POLL_SECONDS
            else:
                self.hot.discard(repo)
                self.repos[repo] = time.time() + COLD_SECONDS
        self.last = sum(self.counts.get(repo, 0) for repo in self.repos)
        return self.last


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
    """One VM when the controller wakes it, with one or more runners in it. Each runner takes one job. The VM is
    deleted when every runner has run its job, when some have and the rest sat idle for IDLE_RECYCLE seconds, or when
    none got a job and no job was queued for IDLE_RECYCLE seconds. Between VMs the slot holds nothing."""

    def __init__(
        self,
        index: int,
        args: argparse.Namespace,
        group: int,
        stop: threading.Event,
        idle_wanted: Callable[[], int],
    ) -> None:
        super().__init__(daemon=True, name=f"slot-{index}")
        self.index = index
        self.args = args
        self.group = group
        self.stop = stop
        self.idle_wanted = idle_wanted
        self.wake = threading.Event()
        self.state = "idle"  # idle: no VM; booting: until a runner can take a job; up
        self.vm: str | None = None
        self.runner_ids: list[int] = []
        self.ready = False
        self.failures = 0

    def run(self) -> None:
        """One VM per wake-up until asked to stop; a failed round waits and tries again, five at most."""
        while not self.stop.is_set():
            self.wake.wait()
            self.wake.clear()
            if self.stop.is_set():
                break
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
        self.state = "booting"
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
                result = vm_exec(name, job_command(folder, configs[seat]), check=False)
                done[seat] = True
                tail = (result.stdout or "").strip().splitlines()[-2:]
                log(f"slot {self.index}: {name}-{seat} done ({result.returncode}): {' | '.join(tail)[-200:]}")

            threads = [threading.Thread(target=seat_run, args=(seat,), daemon=True) for seat in range(seats)]
            for thread in threads:
                thread.start()
            self.ready = True
            self.state = "up"
            log(f"slot {self.index}: {name} waits for jobs, {seats} runner(s)")
            idle_since: float | None = None
            while not all(done) and process.poll() is None:
                time.sleep(5)
                if may_delete(done, self.free_count(), self.idle_wanted()):
                    idle_since = idle_since or time.time()
                    if time.time() - idle_since >= IDLE_RECYCLE:
                        log(f"slot {self.index}: {name} " + ("used and idle" if any(done) else "never got a job") + ", deleting it")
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
            self.state = "idle"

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

    def pending_seats(self) -> int:
        """Runners of a VM that is still booting: they will be free soon, so no second VM starts for the same job."""
        return self.args.runners_per_vm if self.state == "booting" else 0


def variable_name(args: argparse.Namespace) -> str:
    return "OWN_RUNNER_" + "".join(c if c.isalnum() else "_" for c in args.name).upper()


def check_name(parser: argparse.ArgumentParser, args: argparse.Namespace) -> None:
    """Refuses a machine whose heartbeat would overwrite the list of people that actions/plan reads."""
    if variable_name(args) == "OWN_RUNNER_AUTHORS":
        parser.error("--name authors is taken: OWN_RUNNER_AUTHORS lists the people whose pull requests an own machine runs")


def set_variable(args: argparse.Namespace, seen: int) -> None:
    """The heartbeat: when this machine last had a free slot and room for a VM (0: off), its runs-on labels, and the hosted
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
    group = group_id(args.org)
    demand = Demand(args)
    slots = [Slot(i, args, group, stop, lambda: demand.last) for i in range(args.slots)]
    for slot in slots:
        slot.start()
    awake: subprocess.Popen | None = None
    last_beat = 0.0
    last_reason = ""
    log(
        f"serve: on demand, up to {args.slots} VM(s) with {args.runners_per_vm} runner(s) each, "
        f"{args.cpu} CPU and {args.memory_mb} MB per VM, image {args.image}; no VM while idle"
    )
    try:
        while not STOP_FILE.exists() and any(s.is_alive() for s in slots):
            wanted = demand.count()
            free = sum(s.free_count() + s.pending_seats() for s in slots)
            idle = [s for s in slots if s.state == "idle" and s.is_alive()]
            for slot in idle[: vms_to_start(wanted, free, len(idle), args.runners_per_vm)]:
                # A job already sent here is served even when room has gone since: it must not wait for ever.
                ok, why = host_room(args)
                log(f"serve: {wanted} job(s) queued, starting a VM in slot {slot.index}" + ("" if ok else f" although {why}"))
                slot.state = "booting"
                slot.wake.set()
            any_vm = any(s.state != "idle" for s in slots)
            if any_vm and awake is None:
                awake = subprocess.Popen(["caffeinate", "-i", "-w", str(os.getpid())])
            elif not any_vm and awake is not None:
                awake.terminate()
                awake = None
            if time.time() - last_beat >= HEARTBEAT_SECONDS:
                last_beat = time.time()
                capacity = any(s.free_count() for s in slots) or any(s.state == "idle" and s.is_alive() for s in slots)
                ok, why = host_room(args) if capacity else (False, "every slot is busy")
                if ok:
                    set_variable(args, int(time.time()))
                elif why != last_reason:
                    log(f"serve: no heartbeat: {why}")
                last_reason = "" if ok else why
            for _ in range(POLL_SECONDS):
                if STOP_FILE.exists():
                    break
                time.sleep(1)
        log("serve: stopping; no new VM starts, running jobs finish")
        stop.set()
        for slot in slots:
            slot.wake.set()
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
        if awake is not None:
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
    ok, why = host_room(argparse.Namespace(cpu=5, memory_mb=12288, keep_free_percent=15))
    print("room: yes" if ok else f"room: no, {why}")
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
    parser.add_argument("--org", help="the organization whose jobs this machine serves (no default; required)")
    parser.add_argument("--image", default="mac-runner", help="the local Tart VM that job VMs are cloned from")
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
    p.add_argument("--base", default="mac-runner-base")
    p.add_argument("--replace", action="store_true")
    p.set_defaults(func=cmd_prepare)
    p = sub.add_parser("serve", help="take jobs until `off`")
    p.add_argument("--slots", type=int, default=2, choices=[1, 2], help="VMs at once; macOS allows two")
    p.add_argument("--runners-per-vm", type=int, default=1, help="runners sharing one VM; their jobs share its disk and CPU")
    p.add_argument("--cpu", type=int, default=5)
    p.add_argument("--memory-mb", type=int, default=12288)
    p.add_argument(
        "--keep-free-percent",
        type=int,
        default=15,
        help="share of the Mac's memory that must stay free after a VM takes its own; no heartbeat is written below it",
    )
    p.add_argument(
        "--watch",
        nargs="*",
        default=["ci"],
        metavar="REPO",
        help="repositories asked for queued jobs even without an open pull request (the self-test runs in `ci`)",
    )
    p.set_defaults(func=cmd_serve)
    sub.add_parser("off", help="stop taking jobs; running jobs finish").set_defaults(func=cmd_off)
    sub.add_parser("status", help="what runs now").set_defaults(func=cmd_status)
    sub.add_parser("clean", help="remove leftovers of a crashed serve").set_defaults(func=cmd_clean)
    args = parser.parse_args()
    check_name(parser, args)
    if args.command != "prepare" and not args.org:
        parser.error("--org is required: name the organization this machine serves, e.g. --org <org> serve")
    STATE.mkdir(parents=True, exist_ok=True)
    args.func(args)


if __name__ == "__main__":
    main()
