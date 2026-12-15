# Secrets

One tool, `tool/secrets/secrets.sh`, runs every secrets command of a repository. A repository runs it as

```bash
bash tool/ci_tool.sh tool/secrets/secrets.sh <command>
```

It needs `git`, `python3` (standard library only), `perl` (to bound the calls to `bws` and `gh`), and the CLI of the adapters it uses: `gh` for the GitHub store, `bws` for the Bitwarden vault.

## What a repository commits

Three things, and nothing else about secrets:

1. **`secrets.config`**, at the repository root. Lines of `key=value`:

   ```
   vault=bitwarden
   store=github
   deploy=.deploy/secrets.json.example
   runtime=.env.example
   environments=dev staging prod
   ```

   - `vault` names the vault adapter. A name without a slash is one of the adapters shipped in `tool/secrets/vault/`. A path with a slash is a file of the repository, run as the adapter, so a repository may use an adapter of its own.
   - `store` names the CI store adapter the same way, from `tool/secrets/store/`.
   - `deploy` and `runtime` name the two declaration files. Either may be left out, but not both.
   - `environments` lists the deployable environments, space-separated. An empty value means the repository has none, and its secrets are repository secrets.
   - A missing `vault=`, `store=` or `environments=` line, an unknown key and a key set twice are each refused with the line number.

2. **The deploy-time declaration**, as a JSON example (`deploy=`). Its keys are the names of the deploy-time credentials; its values are ignored and should be empty.

3. **The runtime declaration**, as a `.env` example (`runtime=`). Its names are the runtime configuration; its values are ignored and should be empty.

The tool reads both files in these formats, so a repository keeps its files as they are.

## The two kinds of secret

- **Deploy-time credentials** are read by the deploy script on the machine that deploys: an SSH key, a server address, a registry token. They are declared in the deploy file.
- **Runtime configuration** is read by the application on the server: a database URL, a feature flag. It is declared in the runtime file.

The two stay apart. A name lives in one file only; the tool refuses a name declared in both (`declared twice`). `materialise` writes each kind to its own file, so a deploy-time credential never lands in the runtime `.env`.

## Names

A name is the upper-cased key of the declaration, with nested JSON keys joined by `_`:

- in the `.env` example, the name is the key as written: `DATABASE_URL`;
- in the JSON example, `{"server": {"ip": ""}}` is the name `SERVER_IP`, and `{"app": {"domain": ""}}` is `APP_DOMAIN`.

A key that does not make a name (one with a dash, say) is refused by name. A JSON list is refused: a declared key is a string or an object.

## What a developer keeps on their machine

Identity is the developer's and never in a repository. For the Bitwarden vault it is one file, outside every repository:

```
${XDG_CONFIG_HOME:-$HOME/.config}/ci-secrets/settings
```

with three lines:

```
bitwarden_server=<the server's URL>
bitwarden_project=<the project's ID, or its name>
token_command=<a command that prints the access token>
```

A project setting that is an ID is used as it is. A name is resolved through `bws project list` to the one project of that name; the adapter refuses when no project or more than one project has the name, and names the count.

The token reaches `bws` in its `BWS_ACCESS_TOKEN` environment variable and never in an argument. A missing line is refused with the file's path and the line it needs.

A developer with no vault sets `vault=local-file` in their own clone's `secrets.config` and needs nothing else. The local-file vault keeps every value in one plain-text file outside the repository, `${XDG_DATA_HOME:-$HOME/.local/share}/ci-secrets/<repository>.env`, created mode 600. The tool says it is plain text each time the adapter runs.

## Vault names

A value in the vault is named `<repository>/<env>/<NAME>`, or `<repository>/<NAME>` when the repository has no environments. The repository name is the last part of the checkout's `origin` remote, without `.git`. A checkout with no `origin` remote is refused. It is the same last name part the vault's existing key names use, so a repository that moves to this tool keeps its keys as they are.

## Commands

| Command | Does |
|---|---|
| `check` | names every declared name with no vault value, per environment; exits 1 when any is missing |
| `set <env>/<NAME>` | writes the value, read from stdin, to the vault, then to the store. One trailing newline of the input is not part of the value |
| `get <env>/<NAME>` | prints the vault's value, with no newline added |
| `list [<env>]` | lists the vault's names for an environment, with the time each last changed when the vault knows it |
| `rm <env>/<NAME>` | removes the value from the vault and the store |
| `upload <env\|all>` | copies every declared value from the vault to the store. It checks every name first and uploads nothing when one is missing |
| `materialise <env> <dir> [--from-json]` | writes the runtime `.env` and the deploy-time JSON into `<dir>`, mode 600, named as the examples are without `.example`. `--from-json` reads one JSON object of names and values on stdin, for a CI job that holds its values in the store |
| `drift` | names, per environment, each declared name missing from the vault or the store, each name in the vault or the store that is not declared, and each store copy older than its vault entry. The age is compared only where both report a time: the Bitwarden vault's `revisionDate` and GitHub's `updatedAt`; the local-file vault reports none |

Every value is read without echo. There is no command that prints every value.

## Adapter contract

An adapter is a bash script. The tool runs it with the command and the key as arguments; a value is never an argument.

### Vault adapter

| Call | Contract |
|---|---|
| `<adapter> get <key>` | prints the value to stdout, exits non-zero when there is none |
| `<adapter> set <key>` | reads the value from stdin |
| `<adapter> list <prefix>` | one line per key under the prefix: `<key>`, then a tab and the time it last changed when the vault knows it |
| `<adapter> rm <key>` | removes the key; a key that is not there is not an error |

### Store adapter

A store is write-only: it never returns a value.

| Call | Contract |
|---|---|
| `<adapter> set <env> <NAME>` | reads the value from stdin. An empty `<env>` is the repository's own secrets |
| `<adapter> rm <env> <NAME>` | removes the secret; one that is not there is not an error |
| `<adapter> list <env>` | one line per name: `<NAME>`, a tab, and the time it last changed |

### Rules every adapter keeps

- It never prints a value to stderr or stdout except where the contract says so.
- It runs each call to an outside program through `bounded` from `tool/ci/wait_lib.sh`, with the limit `CI_SECRETS_BOUND_SECONDS`, which the tool sets (60 by default); a call that reaches the limit fails the adapter. `bounded` starts its command with stdin from /dev/null, so a command that needs the value on stdin takes it through an explicit redirection.
- It never reads a secret from its own arguments or its environment unless the contract names the environment variable.

The shipped adapters are `vault/bitwarden.sh`, `vault/local-file.sh` and `store/github.sh`. Their tests are in `tool/secrets/secrets_test.sh`, which runs against the local-file vault and stub `gh` and `bws` programs, with no network.

## Setting a value in the Bitwarden vault

The adapter was written against `bws` 2.0.0, which takes a secret's value only as a command-line argument (`secret create <KEY> <VALUE> <PROJECT_ID>` and `secret edit --value <VALUE> <ID>`). The adapter's `set` reads the value from stdin, as the contract says, and hands it to `bws` as that argument. For the length of the call the value is on `bws`'s command line, where other processes of the same machine can read it. The upstream report is bitwarden/sdk-sm issue 1568; the adapter changes once `bws` reads the value from stdin.
