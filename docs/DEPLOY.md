# Deploying an app to its server

`tool/deploy/deploy.sh` deploys one repository's app to its own server. It builds the image for the server's architecture, copies the image and the compose files, starts the containers, writes the proxy site and sets the DNS record. A repository keeps only its own facts: a settings file, its runtime `.env`, its secret names and its compose files.

## Running it

```bash
bash tool/ci_tool.sh tool/deploy/deploy.sh deploy
```

A repository gets the engine the same way it gets every whuppi/ci tool: through the committed wrapper `tool/ci_tool.sh`, which fetches the tool at the pinned release. The argument after the tool path is the repository's deploy folder. The project root is its parent. The engine reads these files from the folder, and refuses to run until each one is in place:

| File | Holds | Committed |
|---|---|---|
| `deploy.config` | the non-secret settings (below) | yes |
| `.env.example`, `.env` | the runtime configuration; the example lists every name | the example yes, `.env` never |
| `.deploy/secrets.json.example` | the deploy-time secrets, nested as `server.ip`; the example lists every name | yes |
| `.deploy/secrets.json` | the values of the deploy-time secrets, written from the vault | never |

## `deploy.config`

Flat `KEY=value` lines, no secrets in them. Every key is required, except `DNS`, which may be empty.

| Key | Meaning |
|---|---|
| `DOCKERFILE` | the Dockerfile to build, relative to the project root |
| `COMPOSE_FILES` | the compose files, by name in the deploy folder, separated by spaces; they run in the order given |
| `PROXY_TEMPLATE` | the proxy site template, relative to the deploy folder; `{{DOMAIN}}` and `{{PORT}}` are replaced |
| `SERVER_APPS_DIR` | the absolute folder on the server that holds each app's folder |
| `DNS` | `porkbun`, the path of the repository's own DNS adapter, or empty for no DNS step |

`CONTAINER_NAME`, `IMAGE_NAME` and `APP_PORT` come from `.env`.

## What is checked before anything is sent

- Each name of `.env.example` is in `.env`, and has a value unless the example marks it optional: a line `# optional` directly above the name.
- Each path of `secrets.json.example` is set in `secrets.json`. A value of `""` in the example marks the key optional.
- `deploy.config` has every key, no unknown key, and only plain relative paths.
- The Dockerfile, the proxy template and each compose file exist.

## The server's host key

A connection is always verified. The engine writes a `known_hosts` file from `server.host_key` and connects with `StrictHostKeyChecking=yes`, so the server must be the one recorded. A deploy refuses when:

- `server.host_key` is missing, including on the first deploy to a server;
- the key the server presents does not match, and the refusal names the host.

Record the key once, when the server is provisioned. Take the key line from `ssh-keyscan` and drop its host field, so the value is the key type and the base64 key:

```bash
ssh-keyscan -t ed25519 SERVER_IP | cut -d' ' -f2-
```

Put that value in the deploy-time secret `server.host_key`. The secrets tool joins it to the CI copy as `SERVER_HOST_KEY`.

## DNS

With `DNS=porkbun`, the engine runs `tool/deploy/dns/porkbun.sh`, which sets the app's A record: it deletes the old record, then creates the new one. With another value, it runs the repository's own adapter at that path. Any adapter has this contract:

```bash
<adapter> upsert <name> <type> <value>
```

It runs with `DEPLOY_SECRETS_FILE` set to the secrets file, reads its keys from there, and exits 0 when the record is set. A failure is named in the output and the deploy goes on, as it always has.

## Tests

`make test-tools` runs `tool/deploy/deploy_test.sh`, `tool/deploy/ssh_test.sh` and `tool/deploy/dns/porkbun_test.sh`. They run against stub `ssh`, `scp`, `docker` and `curl` on the PATH, so no server is reached. `tool/ci/lint_actions.sh` refuses any connection that turns host checking off, anywhere in the tree.
