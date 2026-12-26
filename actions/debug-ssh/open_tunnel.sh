#!/usr/bin/env bash
# Opens SSH into the runner: sshd, the triggering user's GitHub keys and a bore
# tunnel, on a Linux, macOS or Windows (Git bash) runner, chosen by RUNNER_OS.
# Returns once the tunnel is up; the tunnel and sshd live on in the background.
#
# The debug-ssh action's tunnel logic: action.yml only calls this script. The
# bore download goes through tool/fetch_verified.sh with the pin in
# tool/versions.env, both found from this file's own location. The authorized
# keys go into files and are never printed.
#
# Env: INPUTS_GITHUB_USER (the GitHub user whose keys are authorized; empty means
# ACTOR), ACTOR (the user who triggered the run), INPUTS_OPTIONAL ("true": a tunnel that
# does not open only warns and the script exits 0), GITHUB_STEP_SUMMARY.
# Result: <tmp>/ssh-info/connect.txt (the ssh command, pinned to the runner's host key)
# and port.txt. The job's log prints the host key as one line, [bore.pub]:<port> ssh-ed25519
# <key>, which tool/debug-ssh/connect.sh takes as its third argument. The log is the trust
# anchor: it reaches the reader over GitHub's HTTPS, and the command pins the key it holds,
# so a connection never trusts the network for the runner's identity.
#
# Overrides for the offline test (open_tunnel_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   DEBUG_SSH_TMP          folder of the bore download, its log and ssh-info (default /tmp)
#   DEBUG_SSH_FETCH        the download script (default tool/fetch_verified.sh)
#   DEBUG_SSH_APT_INSTALL  the apt script, Linux (default tool/ci/apt_install.sh)
#   DEBUG_SSH_UNPACK_ZIP   the unzip script, Windows (default tool/ci/unpack_zip.sh)
#   DEBUG_SSH_HOST_KEY     the sshd host key file (default: the system's ed25519 host key)
#   DEBUG_SSH_PORT_LIMIT   seconds to wait for the tunnel's port (block below, default 30)
#
# Usage: RUNNER_OS=<Linux|macOS|Windows> open_tunnel.sh
: "${DEBUG_SSH_PORT_LIMIT:=30}"    # seconds to wait for bore to print the tunnel's port
: "${DEBUG_SSH_PORT_PAUSE:=0.1}"   # seconds between two looks at bore's log
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"
tmp="${DEBUG_SSH_TMP:-/tmp}"
fetch="${DEBUG_SSH_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
apt_install="${DEBUG_SSH_APT_INSTALL:-$CI_ROOT/tool/ci/apt_install.sh}"
unpack_zip="${DEBUG_SSH_UNPACK_ZIP:-$CI_ROOT/tool/ci/unpack_zip.sh}"

SSH_USER="${INPUTS_GITHUB_USER:-$ACTOR}"
unset GITHUB_TOKEN ACTIONS_RUNTIME_TOKEN ACTIONS_ID_TOKEN_REQUEST_TOKEN

# Windows OpenSSH reads an admin user's keys from ProgramData, not ~/.ssh.
admin_keys_ps='
  $input | Set-Content C:\ProgramData\ssh\administrators_authorized_keys
  icacls C:\ProgramData\ssh\administrators_authorized_keys /inheritance:r /grant "SYSTEM:(R)" /grant "BUILTIN\Administrators:(R)"
'

# Waits up to DEBUG_SSH_PORT_LIMIT seconds for bore to print its port, then reports the
# connection: the notice, the host key line, the step summary and the ssh-info files.
# Takes the system's name for the summary, the login the system's sshd uses and the
# sshd host key file the system keeps.
report() {
  local os="$1" login="$2" key_file="${DEBUG_SSH_HOST_KEY:-$3}" host_key known_line
  local key_re='^ssh-ed25519 [A-Za-z0-9+/=]+$'
  # A missing log is not yet a port: grep's status 2 would end the wait at once.
  bore_has_port() {
    [ -r "$tmp/bore.log" ] && grep -q 'bore\.pub:[0-9]' "$tmp/bore.log"
  }
  WAIT_SUBJECT=debug-ssh wait_until "$DEBUG_SSH_PORT_LIMIT" "$DEBUG_SSH_PORT_PAUSE" bore_has_port || true

  BORE_PORT=$(grep -o 'bore\.pub:[0-9]*' "$tmp/bore.log" | cut -d: -f2 | sed -n 1p || true)
  if [ -z "$BORE_PORT" ]; then
    cat "$tmp/bore.log"
    if [ "$INPUTS_OPTIONAL" = true ]; then echo "::warning::bore tunnel failed — continuing without SSH"; exit 0; fi  # passes: the caller set optional, so SSH may be missing
    echo "::error::debug-ssh: bore tunnel failed; set optional: true to continue without SSH" >&2; exit 1
  fi

  host_key="$(cut -d' ' -f1-2 "$key_file" 2>/dev/null || true)"
  if [[ ! "$host_key" =~ $key_re ]]; then
    echo "::error::debug-ssh: $key_file does not hold an ed25519 host key; the runner cannot be pinned" >&2
    if [ "$INPUTS_OPTIONAL" = true ]; then echo "::warning::runner host key missing — continuing without SSH"; exit 0; fi  # passes: the caller set optional, so SSH may be missing
    exit 1
  fi
  known_line="[bore.pub]:$BORE_PORT $host_key"
  SSH_CMD="(umask 077 && printf '%s\\n' '$known_line' > \"\${TMPDIR:-/tmp}/debug-ssh-known\") && ssh -p $BORE_PORT -o StrictHostKeyChecking=yes -o UserKnownHostsFile=\"\${TMPDIR:-/tmp}/debug-ssh-known\" $login@bore.pub"
  echo "::notice::$SSH_CMD"
  echo "::notice::the runner's host key, the third argument of tool/debug-ssh/connect.sh:"
  echo "$known_line"
  echo "## SSH Connection ($os)" >> "$GITHUB_STEP_SUMMARY"
  echo '```' >> "$GITHUB_STEP_SUMMARY"
  echo "$SSH_CMD" >> "$GITHUB_STEP_SUMMARY"
  echo '```' >> "$GITHUB_STEP_SUMMARY"
  mkdir -p "$tmp/ssh-info"
  echo "$SSH_CMD" > "$tmp/ssh-info/connect.txt"
  echo "$BORE_PORT" > "$tmp/ssh-info/port.txt"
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
  bash "$fetch" \
    "https://github.com/ekzhang/bore/releases/download/$BORE_VERSION/bore-$BORE_VERSION-x86_64-unknown-linux-musl.tar.gz" \
    "$BORE_SHA256_LINUX_X64" "$tmp/bore.tar.gz"
  tar xz -C "$tmp" -f "$tmp/bore.tar.gz"
  chmod +x "$tmp/bore"
  nohup "$tmp/bore" local 2222 --to bore.pub > "$tmp/bore.log" 2>&1 &
  report Linux runner /etc/ssh/ssh_host_ed25519_key.pub
}

macos() {
  mkdir -p ~/.ssh && chmod 700 ~/.ssh
  curl -sS "https://github.com/${SSH_USER}.keys" --max-time 30 >> ~/.ssh/authorized_keys
  chmod 600 ~/.ssh/authorized_keys
  sudo systemsetup -setremotelogin on 2>/dev/null || true
  sudo /usr/sbin/sshd -p 2222 2>/dev/null || true

  source "$CI_ROOT/tool/versions.env"
  bash "$fetch" \
    "https://github.com/ekzhang/bore/releases/download/$BORE_VERSION/bore-$BORE_VERSION-aarch64-apple-darwin.tar.gz" \
    "$BORE_SHA256_MACOS_ARM64" "$tmp/bore.tar.gz"
  tar xz -C "$tmp" -f "$tmp/bore.tar.gz"
  chmod +x "$tmp/bore"
  nohup "$tmp/bore" local 2222 --to bore.pub > "$tmp/bore.log" 2>&1 &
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
  bash "$fetch" \
    "https://github.com/ekzhang/bore/releases/download/$BORE_VERSION/bore-$BORE_VERSION-x86_64-pc-windows-msvc.zip" \
    "$BORE_SHA256_WINDOWS_X64" "$tmp/bore.zip"
  bash "$unpack_zip" "$tmp/bore.zip" "$tmp" && rm "$tmp/bore.zip"

  "$tmp/bore.exe" local 22 --to bore.pub > "$tmp/bore.log" 2>&1 &
  report Windows runneradmin /c/ProgramData/ssh/ssh_host_ed25519_key.pub
}

case "$RUNNER_OS" in
  Linux) linux ;;
  macOS) macos ;;
  Windows) windows ;;
  *) echo "::error::debug-ssh: Unsupported OS: $RUNNER_OS" >&2; exit 1 ;;
esac
