# The shared pieces of the secrets tool: the configuration, the declarations, the
# adapter calls, the vault names and the .env line. secrets.py holds the commands
# and runs under python3 -I with this folder on its path; docs/SECRETS.md has the
# contract each piece keeps.
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timezone

HERE = ""
ROOT = ""
KEYS = ("vault", "store", "deploy", "runtime", "environments")
NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
USAGE = ("usage: secrets.sh check | set <env>/<NAME> | get <env>/<NAME> | "
         "list [<env>] | rm <env>/<NAME> | upload <env|all> | "
         "materialise <env> <dir> [--from-json] | drift")


def setup(here, root):
    """Sets the tool's folder and the repository root that every path is read from."""
    global HERE, ROOT
    HERE, ROOT = here, root


def die(message, code=1):
    sys.stderr.write("secrets: " + message + "\n")
    sys.exit(code)


def config():
    path = os.path.join(ROOT, "secrets.config")
    if not os.path.isfile(path):
        die("no secrets.config at " + path + ". It needs these two lines:\n"
            "  vault=<adapter name, or a path to the repository's own adapter file>\n"
            "  store=<adapter name>\n"
            "and these, which name the declaration files and the environments:\n"
            "  deploy=<path to the deploy-time JSON example>\n"
            "  runtime=<path to the runtime .env example>\n"
            "  environments=<space-separated names, or empty for none>")
    cfg = {}
    with open(path, encoding="utf-8") as handle:
        for number, raw in enumerate(handle, 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            key, sep, value = line.partition("=")
            if not sep or key not in KEYS:
                die("secrets.config:%d: a line is key=value, the keys being %s"
                    % (number, ", ".join(KEYS)))
            if key in cfg:
                die("secrets.config:%d: %s= is set twice" % (number, key))
            cfg[key] = value.strip()
    for key in ("vault", "store", "environments"):
        if key not in cfg:
            die("secrets.config has no %s= line" % key)
    if not cfg.get("deploy") and not cfg.get("runtime"):
        die("secrets.config names neither deploy= nor runtime=: nothing to declare")
    return cfg


class Adapter:
    def __init__(self, kind, value):
        self.kind = kind
        if "/" in value:
            self.path = os.path.join(ROOT, value)
        else:
            self.path = os.path.join(HERE, kind, value + ".sh")
        if not os.path.isfile(self.path):
            shipped = sorted(name[:-3] for name in os.listdir(os.path.join(HERE, kind))
                             if name.endswith(".sh"))
            die("no %s adapter %r: a name is one of %s; a path with a slash is a file "
                "of the repository" % (self.kind, value, ", ".join(shipped)))

    def run(self, args, data=None):
        proc = subprocess.run(["bash", self.path] + args,
                              input=b"" if data is None else data,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=ROOT)
        if proc.stderr:
            sys.stderr.buffer.write(proc.stderr)
        if proc.returncode != 0:
            die("%s adapter failed on %s (exit %d)"
                % (self.kind, " ".join(args), proc.returncode))
        return proc.stdout

    def listing(self, prefix_args):
        result = {}
        for line in self.run(["list"] + prefix_args).decode("utf-8").splitlines():
            if line:
                key, _, when = line.partition("\t")
                result[key] = when
        return result


def repo_name():
    proc = subprocess.run(["git", "-C", ROOT, "remote", "get-url", "origin"],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if proc.returncode != 0:
        die("the repository has no origin remote; the vault names its secrets by it")
    last = re.split(r"[/:]", proc.stdout.decode("utf-8").strip().rstrip("/"))[-1]
    return last[:-4] if last.endswith(".git") else last


def source(label):
    path = os.path.join(ROOT, label)
    if not os.path.isfile(path):
        die("%s is named in secrets.config but is not a file" % label)
    return path


def declarations(cfg):
    """(name, kind, keys) for each declared name: kind is runtime or deploy, and keys
    is the JSON key path of a deploy name."""
    entries = []
    if cfg.get("runtime"):
        label = cfg["runtime"]
        with open(source(label), encoding="utf-8") as handle:
            for number, raw in enumerate(handle, 1):
                line = raw.strip()
                if not line or line.startswith("#"):
                    continue
                key, sep, _ = line.partition("=")
                if not sep or not NAME.match(key):
                    die("%s:%d: a runtime line is NAME=value" % (label, number))
                entries.append((key, "runtime", None))
    if cfg.get("deploy"):
        label = cfg["deploy"]
        try:
            with open(source(label), encoding="utf-8") as handle:
                document = json.load(handle)
        except ValueError as error:
            die("%s is not JSON: %s" % (label, error))
        leaves = []

        def walk(node, keys):
            if isinstance(node, dict):
                for key in node:
                    walk(node[key], keys + [key])
            elif isinstance(node, list):
                die("%s: a list at %s; a declared key is a string or an object"
                    % (label, "_".join(keys)))
            else:
                leaves.append(keys)

        walk(document, [])
        for keys in leaves:
            name = "_".join(keys).upper()
            if not NAME.match(name):
                die("%s: the key %s does not make a name" % (label, "_".join(keys)))
            entries.append((name, "deploy", keys))
    seen = set()
    for name, _, _ in entries:
        if name in seen:
            die("%s is declared twice" % name)
        seen.add(name)
    return entries


def label(env, name):
    return env + "/" + name if env else name


def key_for(repo, env, name):
    return "%s/%s" % (repo, label(env, name))


def scopes(envs):
    return envs if envs else [""]


def check_env(arg, envs):
    if envs and arg not in envs:
        die("environment %r is not declared; the environments are %s"
            % (arg, ", ".join(envs)))
    if not envs and arg:
        die("this repository has no environments; leave the environment out")


def target(arg, envs, names):
    if envs:
        env, sep, name = arg.partition("/")
        if not sep:
            die("%r needs an environment: <env>/<NAME>; the environments are %s"
                % (arg, ", ".join(envs)))
    else:
        if "/" in arg:
            die("this repository has no environments; write the name alone")
        env, name = "", arg
    check_env(env, envs)
    if name not in names:
        die("%s is not a declared name; secrets.config's files declare %s"
            % (name, ", ".join(names)))
    return env, name


def vault_prefix(repo, env):
    return ["%s/%s/" % (repo, env) if env else "%s/" % repo]


def instant(text):
    """The moment a vault or store reports, or None when the text is not one."""
    if not text:
        return None
    try:
        moment = datetime.fromisoformat(text.replace("Z", "+00:00"))
    except ValueError:
        return None
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return moment


def env_line(name, value):
    if "\n" in value or "\r" in value:
        die("%s holds a line break; a .env file cannot carry it" % name)
    if re.match(r"^[A-Za-z0-9_./:@%+,=-]*$", value):
        return "%s=%s" % (name, value)
    if "'" not in value:
        return "%s='%s'" % (name, value)
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    return '%s="%s"' % (name, escaped)


def write_private(path, text):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as handle:
        handle.write(text.encode("utf-8"))
    os.chmod(path, 0o600)
