#!/usr/bin/env bash
# Proves open_tunnel.sh offline, for each system. Nothing is downloaded, installed or
# opened: stubs stand in for curl, sudo, powershell, uname, the download script, the
# apt script and cloudflared itself, and open_tunnel.sh's folders point inside a
# temporary folder through its own overrides. Covers:
#   Linux    apt, the keys, the sshd settings and sshd through sudo, the pinned
#            cloudflared of each architecture, the printed command, the ssh-info files
#            and the artifact's name, which only this tunnel has
#   macOS    remote login and sshd through sudo, the macOS cloudflared of each architecture
#   Windows  both key files, the PowerShell call, the bare program, port 22
#   all      the login's files are in the folder that action.yml uploads, whose step fails
#            when it finds none; the key and the token never reach the output; the address is read from
#            cloudflared's box alone, and only with a registered connection; a tunnel that
#            does not open fails, or only warns with INPUTS_OPTIONAL=true; an unknown
#            system or architecture fails
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
# shellcheck source=/dev/null
source "$root/tool/versions.env"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/build"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

KEY='ssh-ed25519 AAAATESTKEYMATERIAL tester@example'
TOKEN='tok-secret-value-1234'
HOST_PUB='ssh-ed25519 AAAAHOSTPUBLIC runner@host'
printf '%s\n' "$HOST_PUB" > "$dir/host.pub"
TUNNEL=four-random-test-words.trycloudflare.com
KNOWN_LINE="$TUNNEL ssh-ed25519 AAAAHOSTPUBLIC"
CONNECT="tool/debug-ssh/connect.sh owner/repo 42 '$KNOWN_LINE'"
RELEASE="https://github.com/cloudflare/cloudflared/releases/download/$CLOUDFLARED_VERSION"

# The folder action.yml uploads, with this test's own folder for the runner's: one real path on
# every system. Git Bash's /tmp is another folder than the /tmp an action reads on Windows.
UPLOAD="$(sed -nE 's/^ +path: (.*[^/])\/?$/\1/p' "$here/action.yml")"
[ "$UPLOAD" = '${{ runner.temp }}/ssh-info' ] || fail "action.yml uploads '$UPLOAD', not the ssh-info folder under the runner's temp folder"
INFO="$dir/runner temp${UPLOAD#*\}\}}"
grep -E '^ +if-no-files-found: error$' "$here/action.yml" > /dev/null || fail "action.yml: an upload that finds no login's files does not fail"
ok "action.yml uploads one folder under the runner's temp folder, and fails when it is empty"

# --- the stubs -----------------------------------------------------------

printf '#!/usr/bin/env bash\necho "curl $*" >> "$LOG"\necho "%s"\n' "$KEY" > "$dir/bin/curl"
printf '#!/usr/bin/env bash\necho "$UNAME_M"\n' > "$dir/bin/uname"
# sudo <command...>: logs the call, the token it would see and what it was fed.
cat > "$dir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
echo "sudo $* [token=${GITHUB_TOKEN:-unset}]" >> "$LOG"
if [ ! -t 0 ]; then sed 's/^/stdin: /' >> "$LOG"; fi
STUB
# powershell -Command <text>: logs the text and what it was fed.
cat > "$dir/bin/powershell" <<'STUB'
#!/usr/bin/env bash
echo "powershell $2" >> "$LOG"
if [ ! -t 0 ]; then sed 's/^/stdin: /' >> "$LOG"; fi
[ -z "${PS_FAIL:-}" ] || [ "$2" != "Start-Service sshd" ] || exit 1
STUB
# cloudflared: prints the log that CLOUDFLARED_LOG names, in the program's own words.
cat > "$dir/build/cloudflared" <<'STUB'
#!/usr/bin/env bash
echo "$*" > "$CLOUDFLARED_ARGS"
cat "$FIXTURE/$CLOUDFLARED_LOG.log"
STUB
chmod +x "$dir/build/cloudflared" "$dir/bin/curl" "$dir/bin/uname" "$dir/bin/sudo" "$dir/bin/powershell"
tar -czf "$dir/cloudflared.tgz" -C "$dir/build" cloudflared
# fetch.sh <url> <sha> <dest>
cat > "$dir/fetch.sh" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$LOG"
case "$1" in
  *.tgz) cp "$FIXTURE/cloudflared.tgz" "$3" ;;
  *) cp "$FIXTURE/build/cloudflared" "$3" ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "apt $*" >> "$LOG"\n' > "$dir/apt.sh"
chmod +x "$dir/fetch.sh" "$dir/apt.sh"

# --- cloudflared's logs, line for line as the program writes them -----------

REGISTERED='2026-12-27T09:07:29Z INF Registered tunnel connection connIndex=0 connection=25146383 event=0 ip=198.41.192.7 location=bom03 protocol=quic'
banner() { # banner <address>: the box that holds the tunnel's address
  echo '2026-12-27T09:07:24Z INF Requesting new quick Tunnel on trycloudflare.com...'
  echo '2026-12-27T09:07:28Z INF +--------------------------------------------------------------------------------------------+'
  echo '2026-12-27T09:07:28Z INF |  Your quick Tunnel has been created! Visit it at (it may take some time to be reachable):  |'
  printf '2026-12-27T09:07:28Z INF |  %-90s|\n' "$1"
  echo '2026-12-27T09:07:28Z INF +--------------------------------------------------------------------------------------------+'
}
{ banner "https://$TUNNEL"; echo "$REGISTERED"; } > "$dir/open.log"
: > "$dir/silent.log"
# The service refused: the failure line holds an address of the same domain.
printf '%s\n' '2026-12-27T09:07:24Z INF Requesting new quick Tunnel on trycloudflare.com...' \
  'failed to request quick Tunnel: Post "https://api.trycloudflare.com/tunnel": dial tcp: lookup api.trycloudflare.com: no such host' > "$dir/refused.log"
banner "https://$TUNNEL" > "$dir/unregistered.log"
# A registered connection, and addresses in every place but the box.
{
  printf '%s\n' "2026-12-27T09:07:28Z ERR Post \"https://api.trycloudflare.com/tunnel\" failed" \
    "https://api.trycloudflare.com" "2026-12-27T09:07:28Z INF https://api.trycloudflare.com"
  banner "see https://api.trycloudflare.com"
  banner "https://api.trycloudflare.com/tunnel"
  banner "https://trycloudflare.com.example.org"
  echo "$REGISTERED"
} > "$dir/elsewhere.log"
{ cat "$dir/elsewhere.log"; banner "https://$TUNNEL"; } > "$dir/noisy.log"

# --- running the script --------------------------------------------------

# run <expected exit> <system> [VAR=value...]: a fresh home and tmp folder per run;
# output in $dir/out, the call log in $dir/log.
run() {
  local want="$1" os="$2" got=0
  shift 2
  rm -rf "${dir:?}/home" "${dir:?}/tmp" "${dir:?}/runner temp"; mkdir -p "$dir/home" "$dir/tmp" "$dir/runner temp"
  : > "$dir/log"; : > "$dir/summary"; : > "$dir/output"
  env RUNNER_OS="$os" HOME="$dir/home" LOG="$dir/log" FIXTURE="$dir" CLOUDFLARED_ARGS="$dir/cloudflared-args" \
    CLOUDFLARED_LOG=open UNAME_M=x86_64 GITHUB_REPOSITORY=owner/repo GITHUB_RUN_ID=42 \
    RESULT_FILE="$dir/output" GITHUB_STEP_SUMMARY="$dir/summary" GITHUB_TOKEN="$TOKEN" ACTOR=actor-user INPUTS_GITHUB_USER= INPUTS_OPTIONAL=false \
    RUNNER_TEMP="$dir/runner temp" DEBUG_SSH_TMP="$dir/tmp" DEBUG_SSH_FETCH="$dir/fetch.sh" DEBUG_SSH_APT_INSTALL="$dir/apt.sh" \
    DEBUG_SSH_HOST_KEY="$dir/host.pub" PATH="$dir/bin:$PATH" "$@" \
    bash "$here/open_tunnel.sh" > "$dir/out" 2>&1 < /dev/null || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$os: exit $got, expected $want"; fi
}
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
summary_ok() { # summary_ok <system> <login>
  printf '## SSH Connection (%s)\nFrom a clone of whuppi/ci:\n```\n%s\n```\n' "$1" "$CONNECT" > "$dir/want"
  cmp -s "$dir/summary" "$dir/want" || { diff "$dir/want" "$dir/summary" >&2 || true; fail "$1: the step summary differs"; }
  has "$dir/out" "::notice::from a clone of whuppi/ci: $CONNECT"
  grep -Fx -- "$KNOWN_LINE" "$dir/out" > /dev/null || fail "$1: the host key line does not stand alone in the log"
  [ "$(cat "$INFO/connect.txt")" = "$2@$TUNNEL" ] || fail "$1: connect.txt"
  [ "$(cat "$INFO/host.txt")" = "$TUNNEL" ] || fail "$1: host.txt"
  [ "$(cat "$dir/output")" = "artifact=ssh-info-four-random-test-words" ] || fail "$1: the artifact's name: $(cat "$dir/output")"
}
nothing_leaks() { # the key and the token reach neither the output nor the summary
  hasnt "$dir/out" AAAATESTKEYMATERIAL
  hasnt "$dir/out" "$TOKEN"
  hasnt "$dir/summary" AAAATESTKEYMATERIAL
}
no_tunnel() { # no_tunnel <system>: nothing was reported as open
  [ ! -e "$INFO" ] || fail "$1: ssh-info written for a tunnel that never opened"
  [ ! -s "$dir/summary" ] || fail "$1: a summary written for a tunnel that never opened"
  [ ! -s "$dir/output" ] || fail "$1: an artifact named for a tunnel that never opened"
  hasnt "$dir/out" "::notice::"
}

# --- Linux ---------------------------------------------------------------

run 0 Linux
has "$dir/log" "apt openssh-server"
has "$dir/log" "curl -sS https://github.com/actor-user.keys"
has "$dir/home/.ssh/authorized_keys" "$KEY"
[ "$(ls -l "$dir/home/.ssh/authorized_keys" | cut -c1-10)" = "-rw-------" ] || fail "Linux: authorized_keys is not mode 600"
has "$dir/log" "sudo mkdir -p /run/sshd [token=unset]"
has "$dir/log" "sudo tee /etc/ssh/sshd_config.d/debug.conf [token=unset]"
has "$dir/log" "stdin: Port 2222"
has "$dir/log" "stdin: PermitRootLogin no"
has "$dir/log" "sudo /usr/sbin/sshd -p 2222 [token=unset]"
has "$dir/log" "fetch $RELEASE/cloudflared-linux-amd64 $CLOUDFLARED_SHA256_LINUX_X64"
[ "$(cat "$dir/cloudflared-args")" = "tunnel --no-autoupdate --url tcp://localhost:2222" ] || fail "Linux: cloudflared arguments"
summary_ok Linux runner
nothing_leaks
ok "Linux: apt, keys, sshd through sudo without the token, the pinned cloudflared, the printed command; nothing secret is printed"

run 0 Linux UNAME_M=aarch64
has "$dir/log" "fetch $RELEASE/cloudflared-linux-arm64 $CLOUDFLARED_SHA256_LINUX_ARM64"
summary_ok Linux runner
ok "Linux: an arm64 runner gets the arm64 cloudflared"

run 0 Linux INPUTS_GITHUB_USER=other-user
has "$dir/log" "curl -sS https://github.com/other-user.keys"
ok "Linux: the input user's keys are used in place of the actor's"

# --- macOS ---------------------------------------------------------------

run 0 macOS UNAME_M=arm64
has "$dir/log" "sudo systemsetup -setremotelogin on [token=unset]"
has "$dir/log" "sudo /usr/sbin/sshd -p 2222 [token=unset]"
has "$dir/log" "fetch $RELEASE/cloudflared-darwin-arm64.tgz $CLOUDFLARED_SHA256_MACOS_ARM64"
hasnt "$dir/log" "apt "
[ "$(cat "$dir/cloudflared-args")" = "tunnel --no-autoupdate --url tcp://localhost:2222" ] || fail "macOS: cloudflared arguments"
summary_ok macOS runner
nothing_leaks
run 0 macOS UNAME_M=x86_64
has "$dir/log" "fetch $RELEASE/cloudflared-darwin-amd64.tgz $CLOUDFLARED_SHA256_MACOS_X64"
summary_ok macOS runner
ok "macOS: remote login and sshd through sudo, the cloudflared of each architecture, no apt"

# --- Windows -------------------------------------------------------------

run 0 Windows
has "$dir/home/.ssh/authorized_keys" "$KEY"
has "$dir/log" 'powershell '
has "$dir/log" 'Set-Content C:\ProgramData\ssh\administrators_authorized_keys'
has "$dir/log" 'icacls C:\ProgramData\ssh\administrators_authorized_keys /inheritance:r /grant "SYSTEM:(R)" /grant "BUILTIN\Administrators:(R)"'
has "$dir/log" "stdin: $KEY"
has "$dir/log" "powershell Start-Service sshd"
has "$dir/log" "fetch $RELEASE/cloudflared-windows-amd64.exe $CLOUDFLARED_SHA256_WINDOWS_X64"
[ "$(cat "$dir/cloudflared-args")" = "tunnel --no-autoupdate --url tcp://localhost:22" ] || fail "Windows: cloudflared arguments"
summary_ok Windows runneradmin
nothing_leaks
ok "Windows: both key files, the PowerShell call, the bare program, port 22, login runneradmin"

# the second service attempt, when the first fails
run 0 Windows PS_FAIL=1
has "$dir/log" "Add-WindowsCapability -Online -Name OpenSSH.Server; Start-Service sshd"
ok "Windows: the service is added when starting it fails"

# --- every system --------------------------------------------------------

for os in Linux macOS Windows; do
  for log in silent refused unregistered elsewhere; do
    run 1 "$os" CLOUDFLARED_LOG="$log" DEBUG_SSH_TUNNEL_LIMIT=0.5
    has "$dir/out" "::error::debug-ssh: Cloudflare tunnel failed; set optional: true to continue without SSH"
    no_tunnel "$os, $log"
    run 0 "$os" CLOUDFLARED_LOG="$log" DEBUG_SSH_TUNNEL_LIMIT=0.5 INPUTS_OPTIONAL=true
    has "$dir/out" "::warning::Cloudflare tunnel failed — continuing without SSH"
    no_tunnel "$os, $log"
  done
  run 1 "$os" DEBUG_SSH_HOST_KEY="$dir/no-such.pub"
  has "$dir/out" "does not hold an ed25519 host key; the runner cannot be pinned"
  no_tunnel "$os, no host key"
  run 0 "$os" DEBUG_SSH_HOST_KEY="$dir/no-such.pub" INPUTS_OPTIONAL=true
  has "$dir/out" "::warning::runner host key missing — continuing without SSH"
  no_tunnel "$os, no host key"
done
ok "a failure line, a box without a registered connection, an address outside the box and a missing host key fail, or only warn with INPUTS_OPTIONAL=true, on each system"

run 1 Linux CLOUDFLARED_LOG=refused DEBUG_SSH_TUNNEL_LIMIT=0.5
has "$dir/out" "failed to request quick Tunnel"
ok "a tunnel that does not open prints cloudflared's log"

run 0 Linux CLOUDFLARED_LOG=noisy
summary_ok Linux runner
ok "the address in the box is taken from a log that holds others"

for os in Linux macOS; do
  run 1 "$os" UNAME_M=riscv64
  has "$dir/out" "::error::debug-ssh: Unsupported arch: riscv64"
done
run 1 Plan9
has "$dir/out" "::error::debug-ssh: Unsupported OS: Plan9"
ok "an unsupported architecture or RUNNER_OS exits 1"

echo "open_tunnel_test: all cases pass"
