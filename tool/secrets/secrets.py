# The commands of the secrets tool; docs/SECRETS.md has them. secrets.sh runs this
# file under python3 -I with the tool's folder, the repository root and the
# command's arguments: check, set, get, list, rm, upload, materialise or drift.
import json
import os
import sys

HERE, ROOT, ARGS = sys.argv[1], sys.argv[2], sys.argv[3:]
sys.path.insert(0, HERE)

from secrets_lib import (USAGE, Adapter, all_scopes, check_env, check_scope,
                         config, declarations, die, env_line, instant, key_for,
                         label, pairs, repo_name, setup, target, vault_prefix,
                         write_private)

COMMANDS = ("check", "set", "get", "list", "rm", "upload", "materialise", "drift")


class Context:
    """What a command reads: the configuration, the declared names with their scopes
    and the two adapters."""

    def __init__(self, cfg):
        self.cfg = cfg
        self.envs = cfg["environments"].split()
        self.entries = declarations(cfg)
        self.names = [name for name, _, _ in self.entries]
        self.scopes = all_scopes(self.entries, self.envs)
        self.pairs = pairs(self.entries, self.envs)
        self.files = [entry for entry in self.entries if entry[1] in ("runtime", "deploy")]
        self.vault = Adapter("vault", cfg["vault"])
        self.store = Adapter("store", cfg["store"])
        self.repo = repo_name()

    def one_target(self, rest):
        if len(rest) != 1:
            die(USAGE, 2)
        return target(rest[0], self.envs, self.entries)

    def missing(self, chosen):
        """The labels of the (scope, name) pairs the vault holds no value for."""
        have = {}
        found = []
        for env, name in chosen:
            if env not in have:
                have[env] = self.vault.listing(vault_prefix(self.repo, env))
            if key_for(self.repo, env, name) not in have[env]:
                found.append(label(env, name))
        return found


def cmd_check(ctx, rest):
    if rest:
        die(USAGE, 2)
    missing = ctx.missing(ctx.pairs)
    for item in missing:
        print("missing: " + item)
    if missing:
        die("%d missing from the vault" % len(missing))
    print("ok: %d names in %d scope(s)" % (len(ctx.names), len(ctx.scopes)))


def cmd_set(ctx, rest):
    env, name = ctx.one_target(rest)
    value = sys.stdin.buffer.read()
    if value.endswith(b"\n"):
        value = value[:-1]
    ctx.vault.run(["set", key_for(ctx.repo, env, name)], data=value)
    ctx.store.run(["set", env, name], data=value)


def cmd_get(ctx, rest):
    env, name = ctx.one_target(rest)
    sys.stdout.buffer.write(ctx.vault.run(["get", key_for(ctx.repo, env, name)]))


def cmd_list(ctx, rest):
    if len(rest) > 1:
        die(USAGE, 2)
    if rest:
        check_scope(rest[0], ctx.envs, ctx.entries)
        chosen = [rest[0]]
    else:
        chosen = ctx.scopes
    for env in chosen:
        for key, when in sorted(ctx.vault.listing(vault_prefix(ctx.repo, env)).items()):
            print(key + ("\t" + when if when else ""))


def cmd_rm(ctx, rest):
    env, name = ctx.one_target(rest)
    ctx.vault.run(["rm", key_for(ctx.repo, env, name)])
    ctx.store.run(["rm", env, name])


def cmd_upload(ctx, rest):
    if len(rest) != 1:
        die(USAGE, 2)
    if rest[0] == "all":
        chosen = ctx.pairs
    else:
        check_scope(rest[0], ctx.envs, ctx.entries)
        chosen = [(env, name) for env, name in ctx.pairs if env == rest[0]]
    missing = ctx.missing(chosen)
    if missing:
        die("nothing uploaded; missing from the vault: " + ", ".join(missing))
    for env, name in chosen:
        value = ctx.vault.run(["get", key_for(ctx.repo, env, name)])
        ctx.store.run(["set", env, name], data=value)
        print("uploaded: " + label(env, name))


def write_files(cfg, entries, values, outdir):
    """Writes the runtime .env and the deploy-time JSON, named as their examples are
    without the .example suffix, mode 600."""
    if cfg.get("runtime"):
        out_name = os.path.basename(cfg["runtime"])
        out_name = out_name[:-8] if out_name.endswith(".example") else out_name
        lines = [env_line(name, values[name]) for name, src, _ in entries if src == "runtime"]
        write_private(os.path.join(outdir, out_name), "\n".join(lines) + "\n")
    if cfg.get("deploy"):
        out_name = os.path.basename(cfg["deploy"])
        out_name = out_name[:-8] if out_name.endswith(".example") else out_name
        nested = {}
        for name, src, keys in entries:
            if src != "deploy":
                continue
            node = nested
            for key in keys[:-1]:
                node = node.setdefault(key, {})
            node[keys[-1]] = values[name]
        write_private(os.path.join(outdir, out_name), json.dumps(nested, indent=2) + "\n")


def cmd_materialise(ctx, rest):
    from_json = "--from-json" in rest
    rest = [arg for arg in rest if arg != "--from-json"]
    if ctx.envs:
        if len(rest) != 2:
            die(USAGE, 2)
        env, outdir = rest
        check_env(env, ctx.envs)
    else:
        if len(rest) != 1:
            die(USAGE, 2)
        env, outdir = "", rest[0]
    if from_json:
        values = json.loads(sys.stdin.buffer.read().decode("utf-8"))
        missing = [name for name, _, _ in ctx.files if name not in values]
    else:
        have = ctx.vault.listing(vault_prefix(ctx.repo, env))
        missing = [name for name, _, _ in ctx.files
                   if key_for(ctx.repo, env, name) not in have]
    if missing:
        die("missing for %s: %s" % (env or "the repository", ", ".join(missing)))
    if not from_json:
        values = {name: ctx.vault.run(["get", key_for(ctx.repo, env, name)]).decode("utf-8")
                  for name, _, _ in ctx.files}
    values = {name: str(value) for name, value in values.items()}
    write_files(ctx.cfg, ctx.files, values, outdir)
    print("written to " + outdir)


def cmd_drift(ctx, rest):
    if rest:
        die(USAGE, 2)
    findings = []
    for env in ctx.scopes:
        declared = {name for scope, name in ctx.pairs if scope == env}
        prefix = vault_prefix(ctx.repo, env)[0]
        vault_times = {key[len(prefix):]: when
                       for key, when in ctx.vault.listing([prefix]).items()
                       if "/" not in key[len(prefix):]}
        store_times = ctx.store.listing([env])
        in_vault, in_store = set(vault_times), set(store_times)
        for name in sorted(declared - in_vault):
            findings.append("vault-missing: " + label(env, name))
        for name in sorted(declared - in_store):
            findings.append("store-missing: " + label(env, name))
        for name in sorted(declared & in_vault & in_store):
            vault_at = instant(vault_times[name])
            store_at = instant(store_times[name])
            if vault_at and store_at and store_at < vault_at:
                findings.append("store-older: %s (store %s, vault %s)"
                                % (label(env, name), store_times[name], vault_times[name]))
        for name in sorted(in_vault - declared):
            findings.append("vault-extra: " + label(env, name))
        for name in sorted(in_store - declared):
            findings.append("store-extra: " + label(env, name))
    for line in findings:
        print(line)
    if findings:
        die("%d finding(s)" % len(findings))
    print("no drift")


HANDLERS = {"check": cmd_check, "set": cmd_set, "get": cmd_get, "list": cmd_list,
            "rm": cmd_rm, "upload": cmd_upload, "materialise": cmd_materialise,
            "drift": cmd_drift}


def main():
    setup(HERE, ROOT)
    if not ARGS or ARGS[0] not in COMMANDS:
        die(USAGE, 2)
    HANDLERS[ARGS[0]](Context(config()), ARGS[1:])


main()
