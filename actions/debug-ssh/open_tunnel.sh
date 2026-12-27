#!/usr/bin/env bash
# Opens SSH into the runner: sshd, the triggering user's GitHub keys and a Cloudflare
# quick tunnel, on a Linux, macOS or Windows (Git bash) runner, chosen by RUNNER_OS.
# Returns once the tunnel is up; the tunnel and sshd live on in the background.
#
# The debug-ssh action's tunnel logic: action.yml only calls this script. The
# cloudflared download goes through tool/fetch_verified.sh with the pin in
# tool/versions.env, both found from this file's own location. The authorized
# keys go into files and are never printed.
#
# Env: INPUTS_GITHUB_USER (the GitHub user whose keys are authorized; empty means
# ACTOR), ACTOR (the user who triggered the run), INPUTS_OPTIONAL ("true": a tunnel that
# does not open only warns and the script exits 0), GITHUB_STEP_SUMMARY, RUNNER_TEMP, and
# GITHUB_REPOSITORY and GITHUB_RUN_ID for the printed connect command.
# Files: cloudflared and its tunnel.log are in /tmp, and ssh-info is in RUNNER_TEMP, since on
# Windows Git Bash's /tmp is not the /tmp that the upload step reads.
# Result: ssh-info/connect.txt (<login>@<host>) and ssh-info/host.txt (<host>). The job's log
# prints the runner's host key as one line, <host> ssh-ed25519 <key>, which
# tool/debug-ssh/connect.sh takes as its third argument. The log is the trust anchor: it
# reaches the reader over GitHub's HTTPS, and connect.sh pins the key it holds, so a
# connection never trusts the network for the runner's identity.
# The step's result `artifact`, in the file RESULT_FILE names (action.yml names
# GITHUB_OUTPUT), is the name to upload ssh-info under: ssh-info-<first label of the host>,
# which no other job of the run can have.
#
# Overrides for the offline test (open_tunnel_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   DEBUG_SSH_TMP          folder of the cloudflared download and tunnel.log (default /tmp)
#   DEBUG_SSH_FETCH        the download script (default tool/fetch_verified.sh)
#   DEBUG_SSH_APT_INSTALL  the apt script, Linux (default tool/ci/apt_install.sh)
#   DEBUG_SSH_HOST_KEY     the sshd host key file (default: the system's ed25519 host key)
#   DEBUG_SSH_TUNNEL_LIMIT seconds to wait for the tunnel to open (block below, default 30)
#
# Usage: RUNNER_OS=<Linux|macOS|Windows> open_tunnel.sh
: "${DEBUG_SSH_TUNNEL_LIMIT:=30}"    # seconds to wait for cloudflared to open the tunnel
: "${DEBUG_SSH_TUNNEL_PAUSE:=0.1}"   # seconds between two looks at cloudflared's log
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"
tmp="${DEBUG_SSH_TMP:-/tmp}"
info="$RUNNER_TEMP/ssh-info"
fetch="${DEBUG_SSH_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
apt_install="${DEBUG_SSH_APT_INSTALL:-$CI_ROOT/tool/ci/apt_install.sh}"

SSH_USER="${INPUTS_GITHUB_USER:-$ACTOR}"
unset GITHUB_TOKEN ACTIONS_RUNTIME_TOKEN ACTIONS_ID_TOKEN_REQUEST_TOKEN

# Windows OpenSSH reads an admin user's keys from ProgramData, not ~/.ssh.
admin_keys_ps='
  $input | Set-Content C:\ProgramData\ssh\administrators_authorized_keys
  icacls C:\ProgramData\ssh\administrators_authorized_keys /inheritance:r /grant "SYSTEM:(R)" /grant "BUILTIN\Administrators:(R)"
'

# Prints the tunnel's host name, or nothing. cloudflared prints the address alone on one
# line of a box, and only that form is read: its error lines hold addresses too, such as
# https://api.trycloudflare.com/tunnel, which is no tunnel.
tunnel_host() {
  sed -nE 's#^.* INF [|]  +https://([a-z0-9-]+\.trycloudflare\.com) +[|][[:space:]]*$#\1#p' "$tmp/tunnel.log" | sed -n 1p
}

# True once the log holds both the address and a registered connection: the address is
# printed first, and leads nowhere until a connection is registered.
tunnel_is_open() {
  [ -r "$tmp/tunnel.log" ] && [ -n "$(tunnel_host)" ] \
    && grep 'Registered tunnel connection' "$tmp/tunnel.log" > /dev/null
}

# Ends the script for a tunnel that did not open, after printing cloudflared's log.
tunnel_failed() {
  [ ! -r "$tmp/tunnel.log" ] || cat "$tmp/tunnel.log"
  if [ "$INPUTS_OPTIONAL" = true ]; then echo "::warning::Cloudflare tunnel failed — continuing without SSH"; exit 0; fi  # passes: the caller set optional, so SSH may be missing
  echo "::error::debug-ssh: Cloudflare tunnel failed; set optional: true to continue without SSH" >&2; exit 1
}

# Waits up to DEBUG_SSH_TUNNEL_LIMIT seconds for the tunnel to open, then reports the
# connection: the notice, the host key line, the step summary, the ssh-info files and the
# artifact's name.
# Takes the system's name for the summary, the login the system's sshd uses and the
# sshd host key file the system keeps.
report() {
  local os="$1" login="$2" key_file="${DEBUG_SSH_HOST_KEY:-$3}" host host_key known_line connect
  local key_re='^ssh-ed25519 [A-Za-z0-9+/=]+$' host_re='^[a-z0-9-]+\.trycloudflare\.com$'
  WAIT_SUBJECT=debug-ssh wait_until "$DEBUG_SSH_TUNNEL_LIMIT" "$DEBUG_SSH_TUNNEL_PAUSE" tunnel_is_open || tunnel_failed
  host="$(tunnel_host)"
  [[ "$host" =~ $host_re ]] || tunnel_failed

  host_key="$(cut -d' ' -f1-2 "$key_file" 2>/dev/null || true)"
  if [[ ! "$host_key" =~ $key_re ]]; then
    echo "::error::debug-ssh: $key_file does not hold an ed25519 host key; the runner cannot be pinned" >&2
    if [ "$INPUTS_OPTIONAL" = true ]; then echo "::warning::runner host key missing — continuing without SSH"; exit 0; fi  # passes: the caller set optional, so SSH may be missing
    exit 1
  fi
  known_line="$host $host_key"
  connect="tool/debug-ssh/connect.sh $GITHUB_REPOSITORY $GITHUB_RUN_ID '$known_line'"
  echo "::notice::from a clone of whuppi/ci: $connect"
  echo "::notice::the runner's host key, the third argument of tool/debug-ssh/connect.sh:"
  echo "$known_line"
  echo "## SSH Connection ($os)" >> "$GITHUB_STEP_SUMMARY"
  echo "From a clone of whuppi/ci:" >> "$GITHUB_STEP_SUMMARY"
  echo '```' >> "$GITHUB_STEP_SUMMARY"
  echo "$connect" >> "$GITHUB_STEP_SUMMARY"
  echo '```' >> "$GITHUB_STEP_SUMMARY"
  mkdir -p "$info"
  echo "$login@$host" > "$info/connect.txt"
  echo "$host" > "$info/host.txt"
  write_result artifact "ssh-info-${host%%.*}"
}

# fetch_cloudflared <asset> <sha256> <file>: one asset of the pinned release, verified.
fetch_cloudflared() {
  bash "$fetch" \
    "https://github.com/cloudflare/cloudflared/releases/download/$CLOUDFLARED_VERSION/$1" "$2" "$3"
}

unsupported_arch() {
  echo "::error::debug-ssh: Unsupported arch: $(uname -m)" >&2; exit 1
}

linux() {
  bash "$apt_install" openssh-server
  mkdir -p ~/.ssh && chmod 700 ~/.ssh
  curl -sS "https://github.com/${SSH_USER}.keys" --max-time 30 >> ~/.ssh/authorized_keys
  chmod 600 ~/.ssh/authorized_keys
  sudo mkdir -p /run/sshd
  echo -e "Port 2222\nPasswordAuthentication no\nPubkeyAuthentication yes\nPermitRootLogin no" \
    | sudo tee /etc/ssh/sshd_config.d/debug.conf >/dev/null
  env -u GITHUB_TOKEN -u ACTIONS_RUNTIME_TOKEN -u ACTIONS_ID_TOKEN_REQUEST_TOKEN \
    sudo /usr/sbin/sshd -p 2222

  source "$CI_ROOT/tool/versions.env"
  case "$(uname -m)" in
    x86_64) fetch_cloudflared cloudflared-linux-amd64 "$CLOUDFLARED_SHA256_LINUX_X64" "$tmp/cloudflared" ;;
    aarch64|arm64) fetch_cloudflared cloudflared-linux-arm64 "$CLOUDFLARED_SHA256_LINUX_ARM64" "$tmp/cloudflared" ;;
    *) unsupported_arch ;;
  esac
  chmod +x "$tmp/cloudflared"
  nohup "$tmp/cloudflared" tunnel --no-autoupdate --url tcp://localhost:2222 > "$tmp/tunnel.log" 2>&1 &
  report Linux runner /etc/ssh/ssh_host_ed25519_key.pub
}

macos() {
  mkdir -p ~/.ssh && chmod 700 ~/.ssh
  curl -sS "https://github.com/${SSH_USER}.keys" --max-time 30 >> ~/.ssh/authorized_keys
  chmod 600 ~/.ssh/authorized_keys
  sudo systemsetup -setremotelogin on 2>/dev/null || true
  sudo /usr/sbin/sshd -p 2222 2>/dev/null || true

  source "$CI_ROOT/tool/versions.env"
  case "$(uname -m)" in
    arm64) fetch_cloudflared cloudflared-darwin-arm64.tgz "$CLOUDFLARED_SHA256_MACOS_ARM64" "$tmp/cloudflared.tgz" ;;
    x86_64) fetch_cloudflared cloudflared-darwin-amd64.tgz "$CLOUDFLARED_SHA256_MACOS_X64" "$tmp/cloudflared.tgz" ;;
    *) unsupported_arch ;;
  esac
  tar xz -C "$tmp" -f "$tmp/cloudflared.tgz"
  chmod +x "$tmp/cloudflared"
  nohup "$tmp/cloudflared" tunnel --no-autoupdate --url tcp://localhost:2222 > "$tmp/tunnel.log" 2>&1 &
  report macOS runner /etc/ssh/ssh_host_ed25519_key.pub
}

windows() {
  KEYS=$(curl -sS "https://github.com/${SSH_USER}.keys" --max-time 30)
  mkdir -p ~/.ssh && chmod 700 ~/.ssh
  echo "$KEYS" >> ~/.ssh/authorized_keys
  chmod 600 ~/.ssh/authorized_keys
  # Admin keys file — Windows sshd ignores ~/.ssh for admin accounts
  echo "$KEYS" | powershell -Command "$admin_keys_ps"
  powershell -Command "Start-Service sshd" 2>/dev/null || \
    powershell -Command "Add-WindowsCapability -Online -Name OpenSSH.Server; Start-Service sshd" 2>/dev/null || true

  source "$CI_ROOT/tool/versions.env"
  fetch_cloudflared cloudflared-windows-amd64.exe "$CLOUDFLARED_SHA256_WINDOWS_X64" "$tmp/cloudflared.exe"

  "$tmp/cloudflared.exe" tunnel --no-autoupdate --url tcp://localhost:22 > "$tmp/tunnel.log" 2>&1 &
  report Windows runneradmin /c/ProgramData/ssh/ssh_host_ed25519_key.pub
}

case "$RUNNER_OS" in
  Linux) linux ;;
  macOS) macos ;;
  Windows) windows ;;
  *) echo "::error::debug-ssh: Unsupported OS: $RUNNER_OS" >&2; exit 1 ;;
esac
