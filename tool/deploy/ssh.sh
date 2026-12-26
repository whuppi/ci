#!/usr/bin/env bash
# Connects to a deploy folder's server with the key and the host key its deploy-time secrets hold.
# Sourced by deploy.sh, or run as: ssh.sh <deploy-folder> [command...]. Host checking is always on:
# the server's key is read from server.host_key, and a missing or different key refuses the connection.

# Limits, read here and nowhere else.
SSH_CONNECT_TIMEOUT=20
HOST_KEY_RE='^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/=]+$'
SERVER_IP_RE='^[A-Za-z0-9._:-]+$'
SERVER_USER_RE='^[a-z_][a-z0-9_-]*$'

die() {  # message: stops with it on standard error
  echo "$1" >&2
  exit 1
}

secret_value() {  # secrets-file dotted-path: the value, empty when the key is missing or null
  jq -r --arg p "$2" '(($p | split(".")) as $k | getpath($k)) // empty | tostring' "$1"
}

ssh_prepare() {  # deploy-folder work-folder: sets SERVER_IP, SERVER_USER, SSH_OPTS and SSH_ERR
  local secrets="$1/.deploy/secrets.json" work="$2" key_b64 host_key
  [ -f "$secrets" ] || die "missing $secrets: the deploy-time secrets"
  SERVER_IP="$(secret_value "$secrets" server.ip)"
  SERVER_USER="$(secret_value "$secrets" server.user)"
  key_b64="$(secret_value "$secrets" server.ssh_key_b64)"
  host_key="$(secret_value "$secrets" server.host_key)"
  [ -n "$SERVER_IP" ] && [ -n "$SERVER_USER" ] && [ -n "$key_b64" ] \
    || die "server.ip, server.user and server.ssh_key_b64 must be set in $secrets"
  [[ "$SERVER_IP" =~ $SERVER_IP_RE ]] || die "server.ip in $secrets is not a host address"
  [[ "$SERVER_USER" =~ $SERVER_USER_RE ]] || die "server.user in $secrets is not a user name"
  [ -n "$host_key" ] || die "server.host_key is missing in $secrets: the deploy refuses to connect to $SERVER_IP without the key recorded for it at provisioning"
  [[ "$host_key" =~ $HOST_KEY_RE ]] || die "server.host_key in $secrets is not 'key-type base64-key' for $SERVER_IP: paste the ssh-keyscan line without its host"

  (umask 077 && printf '%s\n' "$key_b64" | base64 -d > "$work/ssh_key")
  chmod 600 "$work/ssh_key"
  printf '%s %s\n' "$SERVER_IP" "$host_key" > "$work/known_hosts"
  SSH_ERR="$work/ssh.err"
  SSH_OPTS=(
    -i "$work/ssh_key"
    -o StrictHostKeyChecking=yes
    -o UserKnownHostsFile="$work/known_hosts"
    -o GlobalKnownHostsFile=/dev/null
    -o BatchMode=yes
    -o ConnectTimeout="$SSH_CONNECT_TIMEOUT"
  )
}

ssh_check() {  # status: names a refused host key, or passes the status on
  local status="$1"
  if [ "$status" -ne 0 ] && grep -q -E 'Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED' "$SSH_ERR"; then
    die "the host key of $SERVER_IP does not match server.host_key: refusing to deploy to $SERVER_IP"
  fi
  cat "$SSH_ERR" >&2
  return "$status"  # passes: the status of the ssh command
}

ssh_run() {  # command...: runs it on the server; standard input passes through
  local status=0
  ssh "${SSH_OPTS[@]}" "$SERVER_USER@$SERVER_IP" "$@" 2>"$SSH_ERR" || status=$?
  ssh_check "$status"
}

ssh_copy() {  # local-path remote-path: copies one file to the server
  local status=0
  scp "${SSH_OPTS[@]}" "$1" "$SERVER_USER@$SERVER_IP:$2" 2>"$SSH_ERR" || status=$?
  ssh_check "$status"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  [ $# -ge 1 ] || die "usage: ssh.sh <deploy-folder> [command...]"
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  ssh_prepare "$1" "$work"
  shift
  if [ $# -gt 0 ]; then
    ssh "${SSH_OPTS[@]}" "$SERVER_USER@$SERVER_IP" "$@"
  else
    ssh "${SSH_OPTS[@]}" "$SERVER_USER@$SERVER_IP"
  fi
fi
