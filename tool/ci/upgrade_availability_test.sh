#!/usr/bin/env bash
# Tests: tool/ci/upgrade.sh
# Proves, offline, how tool/ci/upgrade.sh treats the Ubuntu image of
# capabilities/linux-vm, which is too large to download each day: a copy of the
# script runs with a stub curl that logs every call and answers 200 for a HEAD.
#   check-availability   the image's address gets a HEAD (-I) and never a GET;
#                        a 404 for it fails the run
#   verify-pinned        never asks for the image at all
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
# shellcheck source=/dev/null
source "$root/tool/versions.env"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/repo/tool/ci" "$dir/repo/actions/capabilities/ios-simulator" "$dir/bin"
cp "$root/tool/versions.env" "$dir/repo/tool/"
cp "$root/actions/capabilities/ios-simulator/runtimes.txt" "$dir/repo/actions/capabilities/ios-simulator/"
cp "$here/upgrade.sh" "$here/upgrade_lib.sh" "$here/lib.sh" "$dir/repo/tool/ci/"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# curl stub: logs its arguments; answers the HTTP code in $CODE_FOR_IMAGE for
# the image's address and 200 for every other; a download writes a small body.
cat > "$dir/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CALLS"
url=""
out=""
prev=""
for a in "$@"; do
  [ "$prev" = -o ] && out="$a"
  prev="$a"
  url="$a"
done
code=200
[ "$url" = "$IMAGE" ] && code="${CODE_FOR_IMAGE:-200}"
[ -z "$out" ] || [ "$out" = /dev/null ] || printf 'body' > "$out"
case "$*" in *%\{http_code\}*) printf '%s' "$code" ;; esac
STUB
chmod +x "$dir/bin/curl"

run() {  # mode; sets $status
  : > "$dir/calls"
  status=0
  env CALLS="$dir/calls" IMAGE="$LINUX_VM_UBUNTU_2004_URL" CODE_FOR_IMAGE="${CODE_FOR_IMAGE:-200}" PATH="$dir/bin:$PATH" \
    bash "$dir/repo/tool/ci/upgrade.sh" "$1" > "$dir/out" 2> "$dir/err" || status=$?
}

image_calls() { grep -F -- "$LINUX_VM_UBUNTU_2004_URL" "$dir/calls" || true; }

run check-availability
[ "$status" = 0 ] || { cat "$dir/err" >&2; fail "check-availability exited $status"; }
[ "$(image_calls | wc -l | tr -d ' ')" = 1 ] || fail "the image was asked for $(image_calls | wc -l | tr -d ' ') times, expected once"
case "$(image_calls)" in *" -I"*|*"-IL"*) ;; *) fail "the image was not asked with a HEAD: $(image_calls)" ;; esac
if grep -v -e '-IL' "$dir/calls" > /dev/null; then fail "a call was not a HEAD: $(grep -v -e '-IL' "$dir/calls" | sed -n 1p)"; fi
ok "check-availability sends a HEAD for the image's address and no download"

CODE_FOR_IMAGE=404 run check-availability
[ "$status" = 1 ] || fail "a 404 for the image exited $status, expected 1"
grep -F "ubuntu-image linux-vm gone upstream (404)" "$dir/err" > /dev/null || fail "no error naming the image: $(cat "$dir/err")"
ok "a 404 for the image fails check-availability and names it"

run check-availability
packages="$(awk -F'\t' '$0 !~ /^#/ && $2 == "package" { print $1 }' "$root/actions/capabilities/ios-simulator/runtimes.txt")"
[ -n "$packages" ] || fail "runtimes.txt has no package line, the test proves nothing"
for v in $packages; do
  url_var="IOS_RUNTIME_${v//./_}_URL"
  [ "$(grep -c -F -- "${!url_var}" "$dir/calls")" = 1 ] || fail "the address of the iOS $v package was not asked for once: $(cat "$dir/calls")"
done
ok "check-availability sends one HEAD for the address of every package line of runtimes.txt"

run verify-pinned
[ -z "$(image_calls)" ] || fail "verify-pinned asked for the image: $(image_calls)"
[ -s "$dir/calls" ] || fail "verify-pinned asked for nothing, the test proves nothing"
ok "verify-pinned never asks for the image"
echo "upgrade_availability_test: all cases pass"
