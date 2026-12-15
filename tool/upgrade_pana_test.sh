#!/usr/bin/env bash
# Proves tool/upgrade_pana.sh offline: the pin is read from the tool/versions.env
# of the folder it runs in, never from the folder the script sits in (a package
# runs it from .ci-tool/<ref>/); an exported PANA_VERSION and UPGRADE_PANA_PINS
# win in that order; a package with no pin is named; a match exits 0, drift 1,
# and the script writes no file. pub.dev is a curl stub. No network.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

command -v jq >/dev/null 2>&1 || fail "jq is needed: the script parses pub.dev's answer with it"

ci="$dir/ci/tool"
pkg="$dir/pkg"
empty="$dir/empty"
mkdir -p "$ci" "$pkg/tool" "$empty" "$dir/stubbin"
cp "$here/upgrade_pana.sh" "$ci/upgrade_pana.sh"
printf 'PANA_VERSION="1.2.3"\n' > "$dir/package.env"
cp "$dir/package.env" "$pkg/tool/versions.env"
printf 'PANA_VERSION="9.9.9"\n' > "$dir/script.env"
cp "$dir/script.env" "$ci/versions.env"

# pub.dev's answer: the latest stable version the case names.
cat > "$dir/stubbin/curl" <<'STUB'
#!/usr/bin/env bash
printf '{"latest":{"version":"%s"}}\n' "$STUB_LATEST"
STUB
chmod +x "$dir/stubbin/curl"

# check <folder> <latest> <name> <exit> <text> [VAR=value...]: runs the script
# from <folder> and checks its exit status and that its output holds <text>.
check() {
  local where="$1" latest="$2" name="$3" want="$4" text="$5" status=0 out
  shift 5
  out=$(cd "$where" && env -u PANA_VERSION -u UPGRADE_PANA_PINS STUB_LATEST="$latest" \
    PATH="$dir/stubbin:$PATH" ${@+"$@"} bash "$ci/upgrade_pana.sh" 2>&1) || status=$?
  [ "$status" = "$want" ] || fail "$name: exit $status, want $want: $out"
  case "$out" in
    *"$text"*) ok "$name" ;;
    *) fail "$name: no '$text' in: $out" ;;
  esac
}

check "$pkg" 1.2.3 "a match in the package reads the package's pin" 0 "pana pin 1.2.3 is current"
check "$pkg" 1.2.4 "drift names the package's pin" 1 "pinned here:          1.2.3"
check "$empty" 1.2.3 "a package with no pin is named, never the script's own file" 2 "$empty/tool/versions.env"
check "$pkg" 5.0.0 "an exported PANA_VERSION wins" 0 "pana pin 5.0.0 is current" PANA_VERSION=5.0.0
printf 'PANA_VERSION="2.0.0"\n' > "$dir/other.env"
check "$pkg" 2.0.0 "UPGRADE_PANA_PINS names another file" 0 "pana pin 2.0.0 is current" \
  UPGRADE_PANA_PINS="$dir/other.env"

grep -qx 'PANA_VERSION="1.2.3"' "$pkg/tool/versions.env" || fail "the package's pins file was written"
grep -qx 'PANA_VERSION="9.9.9"' "$ci/versions.env" || fail "the script's own folder's pins file was written"
ok "the script writes no pins file"

echo "upgrade_pana_test: all cases pass"
