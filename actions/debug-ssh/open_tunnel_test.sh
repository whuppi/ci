#!/usr/bin/env bash
# Proves open_tunnel.sh offline, for each system. Nothing is downloaded, installed or
# opened: stubs stand in for curl, sudo, powershell, the download script, the
# apt and unzip scripts and bore itself, and open_tunnel.sh's folders point inside a
# temporary folder through its own overrides. Covers:
#   Linux    apt, the keys, the sshd settings and sshd through sudo, the pinned
#            bore, the printed command and the ssh-info files
#   macOS    remote login and sshd through sudo, the macOS bore
#   Windows  both key files, the PowerShell call, the zip unpacked, port 22
#   all      the key and the token never reach the output; a tunnel that does not
#            open fails, or only warns with INPUTS_OPTIONAL=true; an unknown system fails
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
# The printed command as the job prints it: the known_hosts line written, then ssh pinned to it.
cat > "$dir/pinned.tpl" <<'TPL'
(umask 077 && printf '%s\n' '[bore.pub]:40123 HOSTKEYPART' > "${TMPDIR:-/tmp}/debug-ssh-known") && ssh -p 40123 -o StrictHostKeyChecking=yes -o UserKnownHostsFile="${TMPDIR:-/tmp}/debug-ssh-known" LOGINPART@bore.pub
TPL
pinned() { # pinned <login>: the command the job prints for that login
  printf '%s' "$(sed -e "s/LOGINPART/$1/" -e "s/HOSTKEYPART/ssh-ed25519 AAAAHOSTPUBLIC/" "$dir/pinned.tpl")"
}

# --- the stubs -----------------------------------------------------------

printf '#!/usr/bin/env bash\necho "curl $*" >> "$LOG"\necho "%s"\n' "$KEY" > "$dir/bin/curl"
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
cat > "$dir/build/bore" <<'STUB'
#!/usr/bin/env bash
echo "$*" > "$BORE_ARGS"
if [ -n "${BORE_REFUSED:-}" ]; then echo "Error: could not connect to bore.pub:7835"; exit 1; fi
[ -n "${BORE_SILENT:-}" ] || echo "listening at bore.pub:40123"
STUB
chmod +x "$dir/build/bore" "$dir/bin/curl" "$dir/bin/sudo" "$dir/bin/powershell"
tar -czf "$dir/bore.tar.gz" -C "$dir/build" bore
# fetch.sh <url> <sha> <dest>
cat > "$dir/fetch.sh" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$LOG"
case "$1" in
  *.tar.gz) cp "$FIXTURE/bore.tar.gz" "$3" ;;
  *.zip) : > "$3" ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "apt $*" >> "$LOG"\n' > "$dir/apt.sh"
# unpack.sh <zip> <dest>: puts bore.exe where the real script would
printf '#!/usr/bin/env bash\necho "unpack $*" >> "$LOG"\ncp "$FIXTURE/build/bore" "$2/bore.exe"\n' > "$dir/unpack.sh"
chmod +x "$dir/fetch.sh" "$dir/apt.sh" "$dir/unpack.sh"

# --- running the script --------------------------------------------------

# run <expected exit> <system> [VAR=value...]: a fresh home and tmp folder per run;
# output in $dir/out, the call log in $dir/log.
run() {
  local want="$1" os="$2" got=0
  shift 2
  rm -rf "${dir:?}/home" "${dir:?}/tmp"; mkdir -p "$dir/home" "$dir/tmp"
  : > "$dir/log"; : > "$dir/summary"
  env RUNNER_OS="$os" HOME="$dir/home" LOG="$dir/log" FIXTURE="$dir" BORE_ARGS="$dir/bore-args" \
    GITHUB_STEP_SUMMARY="$dir/summary" GITHUB_TOKEN="$TOKEN" ACTOR=actor-user INPUTS_GITHUB_USER= INPUTS_OPTIONAL=false \
    DEBUG_SSH_TMP="$dir/tmp" DEBUG_SSH_FETCH="$dir/fetch.sh" DEBUG_SSH_APT_INSTALL="$dir/apt.sh" \
    DEBUG_SSH_UNPACK_ZIP="$dir/unpack.sh" DEBUG_SSH_HOST_KEY="$dir/host.pub" PATH="$dir/bin:$PATH" "$@" \
    bash "$here/open_tunnel.sh" > "$dir/out" 2>&1 < /dev/null || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$os: exit $got, expected $want"; fi
}
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
summary_ok() { # summary_ok <system> <login>
  printf '## SSH Connection (%s)\n```\n%s\n```\n' "$1" "$(pinned "$2")" > "$dir/want"
  cmp -s "$dir/summary" "$dir/want" || { diff "$dir/want" "$dir/summary" >&2 || true; fail "$1: the step summary differs"; }
  has "$dir/out" "::notice::$(pinned "$2")"
  has "$dir/out" "[bore.pub]:40123 ssh-ed25519 AAAAHOSTPUBLIC"
  [ "$(cat "$dir/tmp/ssh-info/connect.txt")" = "$(pinned "$2")" ] || fail "$1: connect.txt"
  [ "$(cat "$dir/tmp/ssh-info/port.txt")" = 40123 ] || fail "$1: port.txt"
}
nothing_leaks() { # the key and the token reach neither the output nor the summary
  hasnt "$dir/out" AAAATESTKEYMATERIAL
  hasnt "$dir/out" "$TOKEN"
  hasnt "$dir/summary" AAAATESTKEYMATERIAL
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
has "$dir/log" "fetch https://github.com/ekzhang/bore/releases/download/$BORE_VERSION/bore-$BORE_VERSION-x86_64-unknown-linux-musl.tar.gz $BORE_SHA256_LINUX_X64"
[ "$(cat "$dir/bore-args")" = "local 2222 --to bore.pub" ] || fail "Linux: bore arguments"
summary_ok Linux runner
nothing_leaks
ok "Linux: apt, keys, sshd through sudo without the token, the pinned bore, the printed command; nothing secret is printed"

run 0 Linux INPUTS_GITHUB_USER=other-user
has "$dir/log" "curl -sS https://github.com/other-user.keys"
ok "Linux: the input user's keys are used in place of the actor's"

# --- macOS ---------------------------------------------------------------

run 0 macOS
has "$dir/log" "sudo systemsetup -setremotelogin on [token=unset]"
has "$dir/log" "sudo /usr/sbin/sshd -p 2222 [token=unset]"
has "$dir/log" "fetch https://github.com/ekzhang/bore/releases/download/$BORE_VERSION/bore-$BORE_VERSION-aarch64-apple-darwin.tar.gz $BORE_SHA256_MACOS_ARM64"
hasnt "$dir/log" "apt "
[ "$(cat "$dir/bore-args")" = "local 2222 --to bore.pub" ] || fail "macOS: bore arguments"
summary_ok macOS runner
nothing_leaks
ok "macOS: remote login and sshd through sudo, the macOS bore, no apt"

# --- Windows -------------------------------------------------------------

run 0 Windows
has "$dir/home/.ssh/authorized_keys" "$KEY"
has "$dir/log" 'powershell '
has "$dir/log" 'Set-Content C:\ProgramData\ssh\administrators_authorized_keys'
has "$dir/log" 'icacls C:\ProgramData\ssh\administrators_authorized_keys /inheritance:r /grant "SYSTEM:(R)" /grant "BUILTIN\Administrators:(R)"'
has "$dir/log" "stdin: $KEY"
has "$dir/log" "powershell Start-Service sshd"
has "$dir/log" "fetch https://github.com/ekzhang/bore/releases/download/$BORE_VERSION/bore-$BORE_VERSION-x86_64-pc-windows-msvc.zip $BORE_SHA256_WINDOWS_X64"
has "$dir/log" "unpack $dir/tmp/bore.zip $dir/tmp"
[ ! -e "$dir/tmp/bore.zip" ] || fail "Windows: the zip was left behind"
[ "$(cat "$dir/bore-args")" = "local 22 --to bore.pub" ] || fail "Windows: bore arguments"
summary_ok Windows runneradmin
nothing_leaks
ok "Windows: both key files, the PowerShell call, the zip unpacked and removed, port 22, login runneradmin"

# the second service attempt, when the first fails
run 0 Windows PS_FAIL=1
has "$dir/log" "Add-WindowsCapability -Online -Name OpenSSH.Server; Start-Service sshd"
ok "Windows: the service is added when starting it fails"

# --- every system --------------------------------------------------------

for os in Linux macOS Windows; do
  run 1 "$os" BORE_SILENT=1 DEBUG_SSH_PORT_LIMIT=0.1
  has "$dir/out" "::error::debug-ssh: bore tunnel failed; set optional: true to continue without SSH"
  [ ! -e "$dir/tmp/ssh-info" ] || fail "$os: ssh-info written for a tunnel that never opened"
  run 0 "$os" BORE_SILENT=1 DEBUG_SSH_PORT_LIMIT=0.1 INPUTS_OPTIONAL=true
  has "$dir/out" "::warning::bore tunnel failed — continuing without SSH"
  [ ! -e "$dir/tmp/ssh-info" ] || fail "$os: ssh-info written for a tunnel that never opened"
  run 1 "$os" DEBUG_SSH_HOST_KEY="$dir/no-such.pub"
  has "$dir/out" "does not hold an ed25519 host key; the runner cannot be pinned"
  [ ! -e "$dir/tmp/ssh-info" ] || fail "$os: ssh-info written without a host key to pin"
  run 0 "$os" DEBUG_SSH_HOST_KEY="$dir/no-such.pub" INPUTS_OPTIONAL=true
  has "$dir/out" "::warning::runner host key missing — continuing without SSH"
done
ok "a tunnel that does not open, or a runner without a host key, fails or only warns with INPUTS_OPTIONAL=true, on each system"

run 1 Linux BORE_REFUSED=1 DEBUG_SSH_PORT_LIMIT=0.5
[ ! -e "$dir/tmp/ssh-info" ] || fail "ssh-info written from the address in a failure line"
ok "a failure line that holds an address is not a tunnel"

run 1 Plan9
has "$dir/out" "::error::debug-ssh: Unsupported OS: Plan9"
ok "an unsupported RUNNER_OS exits 1"

echo "open_tunnel_test: all cases pass"
