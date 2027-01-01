# Secrets

One tool, `tool/secrets/secrets.sh`, runs every secrets command of a repository. A repository runs it as

```bash
bash tool/ci_tool.sh tool/secrets/secrets.sh <command>
```

It needs `git`, `python3` (standard library only), `perl` (to bound the calls to `bws` and `gh`), and the CLI of the adapters it uses: `gh` for the GitHub store, `bws` for the Bitwarden vault.

## What a repository commits

1. **`secrets.config`**, at the repository root. Lines of `key=value`:

   ```
   vault=bitwarden
   store=github
   ci=ci.secrets
   org=org.secrets
   deploy=.deploy/secrets.json.example
   runtime=.env.example
   environments=dev staging prod
   ```

   - `vault` names the vault adapter. A name without a slash is one of the adapters shipped in `tool/secrets/vault/`. A path with a slash is a file of the repository, run as the adapter, so a repository may use an adapter of its own.
   - `store` names the CI store adapter the same way, from `tool/secrets/store/`.
   - `ci`, `org`, `deploy` and `runtime` name the declaration files. At least one is named.
   - `environments` lists the deployable environments, space-separated. An empty value means the repository has none, and its secrets are repository secrets. `org` may not be an environment: it is the organisation's scope.
   - A missing `vault=`, `store=` or `environments=` line, an unknown key and a key set twice are each refused with the line number.

2. **The declaration files**, one for each kind of secret below. Every file names its secrets and nothing else.

## The four kinds of secret

- **Deploy-time credentials** are read by the deploy script on the machine that deploys: an SSH key, a server address, a registry token. They are declared in the deploy file (`deploy=`), a JSON example.
- **Runtime configuration** is read by the application on the server: a database URL, a feature flag. It is declared in the runtime file (`runtime=`), a `.env` example.
- **CI secrets** are read by a workflow of this repository, as `secrets.NAME`. They are declared in the CI file (`ci=`), a flat file of `NAME=` lines, and each one is set in every environment of `environments`. Each name has a comment above it that says what it grants.
- **Organisation secrets** are read by a workflow in the context of a repository that calls it, for every repository of the owner. They are declared in the organisation file (`org=`), a flat file of `NAME=` lines, and each one is set in the organisation's store with visibility all, so every repository of the owner can read it. Visibility is all and never a list of repositories: a list would name the packages that use this repository, and this repository names none. The organisation file says so at its top.

The kinds stay apart. A name lives in one file only; the tool refuses a name declared in two (`declared twice`). `materialise` writes the deploy-time and runtime kinds to their own files, so a deploy-time credential never lands in the runtime `.env`, and it writes no CI or organisation secret to any file.

## Names

A name is the upper-cased key of the declaration, with nested JSON keys joined by `_`:

- in the `.env` example, the name is the key as written: `DATABASE_URL`;
- in the JSON example, `{"server": {"ip": ""}}` is the name `SERVER_IP`, and `{"app": {"domain": ""}}` is `APP_DOMAIN`;
- in a flat `ci=` or `org=` file, the name is the key as written: `RELEASE_TOKEN`.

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

A value in the vault is named `<repository>/<env>/<NAME>`, `<repository>/<NAME>` when the repository has no environments, or `<repository>/org/<NAME>` for an organisation secret. The repository name is the last part of the checkout's `origin` remote, without `.git`. A checkout with no `origin` remote is refused.

## Commands

| Command | Does |
|---|---|
| `check` | names every declared name with no vault value, per scope (each environment, and `org` for the organisation's names); exits 1 when any is missing |
| `set <env>/<NAME>` | writes the value, read from stdin, to the vault, then to the store. One trailing newline of the input is not part of the value. An organisation name is set as `org/<NAME>` |
| `get <env>/<NAME>` | prints the vault's value, with no newline added |
| `list [<env>]` | lists the vault's names for a scope, with the time each last changed when the vault knows it. `org` lists the organisation's names |
| `rm <env>/<NAME>` | removes the value from the vault and the store |
| `upload <env\|org\|all>` | copies every declared value of a scope from the vault to the store; `all` is every scope. It checks every name first and uploads nothing when one is missing |
| `materialise <env> <dir> [--from-json]` | writes the runtime `.env` and the deploy-time JSON into `<dir>`, mode 600, named as the examples are without `.example`. `--from-json` reads one JSON object of names and values on stdin, for a CI job that holds its values in the store |
| `drift` | names, per scope, each declared name missing from the vault or the store, each name in the vault or the store that is not declared, and each store copy older than its vault entry. The age is compared only where both report a time: the Bitwarden vault's `revisionDate` and GitHub's `updatedAt`; the local-file vault reports none |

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
| `<adapter> set <env> <NAME>` | reads the value from stdin. An empty `<env>` is the repository's own secrets; `org` is the organisation's secrets of the owner, for every repository of that owner |
| `<adapter> rm <env> <NAME>` | removes the secret; one that is not there is not an error |
| `<adapter> list <env>` | one line per name: `<NAME>`, a tab, and the time it last changed |

The GitHub store sets a secret in an environment only when the environment holds the rules `.github/reviews.yml` states ([Releases wait for a person](ARCHITECTURE.md#releases-wait-for-a-person)). A missing environment is created with those rules, never bare, and an environment that differs from them, or that the file does not state, takes no secret.

A private repository on GitHub's free plan has no environment to hold a secret. Its secrets are repository secrets: `environments=` is empty in `secrets.config`, and `set PUB_CREDENTIALS` puts the publishing secret in the repository. Every workflow of every branch can read it, so anyone who can push a branch can use it; nothing holds it behind a person. A repository that must not accept that becomes public, or takes a plan whose private repositories have environments. The owner of an organisation secret is the owner in the `origin` remote, never typed.

whuppi/ci declares two organisation secrets in `org.secrets`, with what each one grants. `MACOS_VM_IMAGE_KEY` decrypts our copy of a macOS, the disk image of the Intel virtual machine (the arm64 machines take public images and need no key): it opens that image and nothing else, and a leak costs a new image and a new key.

### Rules every adapter keeps

- It never prints a value to stderr or stdout except where the contract says so.
- It runs each call to an outside program through `bounded` from `tool/ci/wait_lib.sh`, with the limit `CI_SECRETS_BOUND_SECONDS`, which the tool sets (60 by default); a call that reaches the limit fails the adapter. `bounded` starts its command with stdin from /dev/null, so a command that needs the value on stdin takes it through an explicit redirection.
- It never reads a secret from its own arguments or its environment unless the contract names the environment variable.

The shipped adapters are `vault/bitwarden.sh`, `vault/local-file.sh` and `store/github.sh`. Their tests are in `tool/secrets/secrets_test.sh`, which runs against the local-file vault and stub `gh` and `bws` programs, with no network.

## Setting a value in the Bitwarden vault

The adapter was written against `bws` 2.0.0, which takes a secret's value only as a command-line argument (`secret create <KEY> <VALUE> <PROJECT_ID>` and `secret edit --value <VALUE> <ID>`). The adapter's `set` reads the value from stdin, as the contract says, and hands it to `bws` as that argument. For the length of the call the value is on `bws`'s command line, where other processes of the same machine can read it. The upstream report is bitwarden/sdk-sm issue 1568; the adapter changes once `bws` reads the value from stdin.
