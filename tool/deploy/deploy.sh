#!/usr/bin/env bash
# Deploys the app of a deploy folder to its server, configured by that folder's deploy.config.
# Usage: deploy.sh <deploy-folder>. The folder holds deploy.config, .env, .env.example,
# .deploy/secrets.json and .deploy/secrets.json.example; the project root is its parent.
set -eo pipefail

# Limits and shapes, read here and nowhere else.
PATH_RE='^[A-Za-z0-9._/-]+$'
NAME_RE='^[A-Za-z0-9][A-Za-z0-9_.-]*$'
IMAGE_RE='^[a-z0-9][a-z0-9._/-]*$'
PORT_RE='^[0-9]+$'
DOMAIN_RE='^[A-Za-z0-9.-]+$'
APPS_DIR_RE='^/[A-Za-z0-9._/-]+$'
CONFIG_KEYS="DOCKERFILE COMPOSE_FILES PROXY_TEMPLATE SERVER_APPS_DIR DNS"

ENGINE_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ssh.sh
. "$ENGINE_DIR/ssh.sh"

[ $# -eq 1 ] || die "usage: deploy.sh <deploy-folder>"
DEPLOY_DIR="$(cd "$1" && pwd)" || die "no such folder: $1"
PROJECT_DIR="$(dirname "$DEPLOY_DIR")"
CONFIG_FILE="$DEPLOY_DIR/deploy.config"
ENV_FILE="$DEPLOY_DIR/.env"
SECRETS_FILE="$DEPLOY_DIR/.deploy/secrets.json"
MISSING=""

valid_path() {  # value key: a relative path of plain characters, with no ..
  [[ "$1" =~ $PATH_RE ]] && [[ "$1" != *..* ]] \
    || die "deploy.config: $2 must be a relative path of letters, digits, dot, dash, underscore and slash: $1"
}

read_config() {
  [ -f "$CONFIG_FILE" ] || die "missing $CONFIG_FILE: the repository's deploy settings"
  local line key value seen=" "
  DOCKERFILE=""; COMPOSE_FILES=""; PROXY_TEMPLATE=""; SERVER_APPS_DIR=""; DNS=""
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "" | "#"*) continue ;; esac
    key="${line%%=*}"
    value="${line#*=}"
    [ "$key" != "$line" ] || die "deploy.config: not a KEY=value line: $line"
    case " $CONFIG_KEYS " in *" $key "*) ;; *) die "deploy.config: unknown key $key" ;; esac
    case "$seen" in *" $key "*) die "deploy.config: $key is set twice" ;; esac
    seen="$seen$key "
    case "$key" in
      DOCKERFILE) DOCKERFILE="$value" ;;
      COMPOSE_FILES) COMPOSE_FILES="$value" ;;
      PROXY_TEMPLATE) PROXY_TEMPLATE="$value" ;;
      SERVER_APPS_DIR) SERVER_APPS_DIR="$value" ;;
      DNS) DNS="$value" ;;
    esac
  done < "$CONFIG_FILE"
  for key in $CONFIG_KEYS; do
    case "$seen" in *" $key "*) ;; *) die "deploy.config: $key is missing" ;; esac
  done
  valid_path "$DOCKERFILE" DOCKERFILE
  valid_path "$PROXY_TEMPLATE" PROXY_TEMPLATE
  [ -n "$COMPOSE_FILES" ] || die "deploy.config: COMPOSE_FILES is empty"
  for f in $COMPOSE_FILES; do
    [[ "$f" =~ $PATH_RE ]] && [[ "$f" != */* ]] \
      || die "deploy.config: COMPOSE_FILES names files in the deploy folder, by name: $f"
  done
  [[ "$SERVER_APPS_DIR" =~ $APPS_DIR_RE ]] && [[ "$SERVER_APPS_DIR" != *..* ]] \
    || die "deploy.config: SERVER_APPS_DIR must be an absolute path on the server: $SERVER_APPS_DIR"
  case "$DNS" in "" | porkbun) ;; *) valid_path "$DNS" DNS ;; esac
  read -r -a COMPOSE_LIST <<< "$COMPOSE_FILES"
}

note_missing() {  # entry: names a key the deploy files lack
  MISSING="$MISSING  $1"$'\n'
}

check_env() {  # the names of .env.example must be in .env; a key with "# optional" above it may be empty
  local example="$1" actual="$2" prev="" line key value
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)= ]]; then
      key="${BASH_REMATCH[1]}"
      if ! grep -q -E "^${key}=" "$actual"; then
        note_missing "$actual lacks $key"
      else
        value="$(grep -E "^${key}=" "$actual" | tail -n 1)" || true
        value="${value#*=}"
        if [ -z "$value" ] && [ "$prev" != "# optional" ]; then
          note_missing "$actual has no value for $key"
        fi
      fi
    fi
    prev="$line"
  done < "$example"
}

check_json() {  # every path of the example must be set in the secrets file; "" in the example marks an optional key
  local example="$1" actual="$2" path mode state
  while IFS=$'\t' read -r path mode; do
    state="$(jq -r --arg p "$path" '(($p | split(".")) as $k | getpath($k)) | if . == null then "missing" elif . == "" then "empty" else "set" end' "$actual")" || state=missing
    case "$state" in
      missing) note_missing "$actual lacks $path" ;;
      empty) [ "$mode" = optional ] || note_missing "$actual has no value for $path" ;;
    esac
  done < <(jq -r 'paths(scalars) as $p | [($p | map(tostring) | join(".")), (if getpath($p) == "" then "optional" else "required" end)] | @tsv' "$example")
}

read_config

[ -f "$DEPLOY_DIR/.env.example" ] || die "missing $DEPLOY_DIR/.env.example: the runtime configuration's names"
[ -f "$DEPLOY_DIR/.deploy/secrets.json.example" ] || die "missing $DEPLOY_DIR/.deploy/secrets.json.example: the deploy-time secrets' names"
[ -f "$ENV_FILE" ] || die "missing $ENV_FILE: copy .env.example and fill it in"
[ -f "$SECRETS_FILE" ] || die "missing $SECRETS_FILE: materialise the deploy-time secrets"
[ -f "$PROJECT_DIR/$DOCKERFILE" ] || die "missing $PROJECT_DIR/$DOCKERFILE"
[ -f "$DEPLOY_DIR/$PROXY_TEMPLATE" ] || die "missing $DEPLOY_DIR/$PROXY_TEMPLATE"
for f in "${COMPOSE_LIST[@]}"; do
  [ -f "$DEPLOY_DIR/$f" ] || die "missing $DEPLOY_DIR/$f"
done

check_env "$DEPLOY_DIR/.env.example" "$ENV_FILE"
check_json "$DEPLOY_DIR/.deploy/secrets.json.example" "$SECRETS_FILE"
[ -z "$MISSING" ] || die "the deploy files lack what their examples list:"$'\n'"$MISSING"

set -a
# shellcheck source=/dev/null
. "$ENV_FILE"
set +a
[[ "$CONTAINER_NAME" =~ $NAME_RE ]] || die "CONTAINER_NAME in $ENV_FILE is missing or not a name"
[[ "$IMAGE_NAME" =~ $IMAGE_RE ]] || die "IMAGE_NAME in $ENV_FILE is missing or not an image name"
[[ "$APP_PORT" =~ $PORT_RE ]] || die "APP_PORT in $ENV_FILE is missing or not a number"

LOCAL_TMP="$(mktemp -d)"
trap 'rm -rf "$LOCAL_TMP"' EXIT
REMOTE_TMP="/tmp/deploy-$CONTAINER_NAME"

ssh_prepare "$DEPLOY_DIR" "$LOCAL_TMP"
APP_DOMAIN="$(secret_value "$SECRETS_FILE" app.domain)"
[[ "$APP_DOMAIN" =~ $DOMAIN_RE ]] || die "app.domain in $SECRETS_FILE is missing or not a domain"

if [ -n "$DNS" ]; then
  case "$DNS" in
    porkbun) adapter="$ENGINE_DIR/dns/porkbun.sh" ;;
    *) adapter="$DEPLOY_DIR/$DNS" ;;
  esac
  [ -f "$adapter" ] || die "DNS adapter not found: $adapter"
  echo "=== Updating DNS ==="
  if DEPLOY_SECRETS_FILE="$SECRETS_FILE" bash "$adapter" upsert "$APP_DOMAIN" A "$SERVER_IP"; then
    echo "DNS updated: $APP_DOMAIN -> $SERVER_IP"
  else
    echo "DNS update failed for $APP_DOMAIN; continuing with deployment"
  fi
fi

echo "=== Building Docker image for target platform ==="
TARGET_ARCH="$(ssh_run uname -m)" || die "cannot read the architecture of $SERVER_IP"
PLATFORM="$(awk -F'\t' -v arch="$TARGET_ARCH" '$0 !~ /^#/ && $1 == arch { print $2; exit }' "$ENGINE_DIR/platforms.txt")"
[ -n "$PLATFORM" ] || die "unsupported architecture on $SERVER_IP: $TARGET_ARCH (no line for it in $ENGINE_DIR/platforms.txt)"
echo "Target: $TARGET_ARCH -> $PLATFORM"

cd "$PROJECT_DIR"
docker buildx build --platform "$PLATFORM" -f "$DOCKERFILE" -t "$IMAGE_NAME:latest" --load .

echo "=== Saving image ==="
docker save "$IMAGE_NAME:latest" | gzip > "$LOCAL_TMP/image.tar.gz"

echo "=== Generating Caddy config ==="
sed -e "s/{{DOMAIN}}/$APP_DOMAIN/g" -e "s/{{PORT}}/$APP_PORT/g" \
  "$DEPLOY_DIR/$PROXY_TEMPLATE" > "$LOCAL_TMP/caddy.conf"

echo "=== Uploading to server ==="
ssh_run mkdir -p "$REMOTE_TMP"
ssh_copy "$LOCAL_TMP/image.tar.gz" "$REMOTE_TMP/"
for f in "${COMPOSE_LIST[@]}"; do
  ssh_copy "$DEPLOY_DIR/$f" "$REMOTE_TMP/"
done
ssh_copy "$ENV_FILE" "$REMOTE_TMP/.env"
ssh_copy "$LOCAL_TMP/caddy.conf" "$REMOTE_TMP/"

echo "=== Deploying on server ==="
ssh_run bash -s -- "$CONTAINER_NAME" "$REMOTE_TMP" "$SERVER_APPS_DIR/$CONTAINER_NAME" "${COMPOSE_LIST[@]}" <<'REMOTE'
set -e
container="$1"
tmp="$2"
apps="$3"
shift 3
flags=()
for f in "$@"; do flags+=(-f "$f"); done

echo "Loading Docker image..."
gunzip -c "$tmp/image.tar.gz" | docker load

mkdir -p "$apps"
for f in "$@" .env; do mv "$tmp/$f" "$apps/"; done
cd "$apps"

docker compose "${flags[@]}" down 2>/dev/null || true
docker compose "${flags[@]}" up -d

echo "=== Configuring Caddy ==="
sudo mkdir -p /etc/caddy/sites
sudo mv "$tmp/caddy.conf" "/etc/caddy/sites/$container.caddy"
sudo systemctl reload caddy

rm -rf "$tmp"

echo "=== Cleaning old images ==="
dangling="$(docker images --filter dangling=true -q)"
if [ -n "$dangling" ]; then docker rmi $dangling 2>/dev/null || true; fi

echo "=== Deployment complete ==="
docker compose "${flags[@]}" ps
REMOTE

echo ""
echo "Deployed to https://$APP_DOMAIN"
