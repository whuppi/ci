# shellcheck shell=bash
# The functions every upgrade script needs. Sourced, never run: this
# repository's tool/ci/upgrade.sh and tool/ci/shared_pins.sh source it, and a
# package's own upgrade script can do the same from a whuppi/ci checkout.
#
#   gh_latest_tag   owner/repo -> the latest release tag, verbatim
#   _fetch          hardened GET
#   version_lt      a b -> true when dotted version a < b
#   newer_than_pin  tool pin latest -> true when latest is not below pin
#   set_kv          KEY value file -> replace KEY="old" with KEY="new"
#   sums_digest     sums-text name -> the digest of that exact file name

gh_latest_tag() {  # owner/repo -> latest release tag, verbatim
  gh api "repos/$1/releases/latest" --jq '.tag_name' 2>/dev/null || true
}

# Hardened GET for the fetches below: fail-closed, capped redirects, and a
# few retries so a transient blip doesn't fail the daily run.
_fetch() { curl -fsSL --retry 3 --retry-delay 2 --max-redirs 5 --connect-timeout 10 --max-time 30 "$@"; }

version_lt() {  # a b -> true when dotted version a < b (numeric per field; BSD-safe, no version-sort flag)
  local IFS=. i a b
  read -ra a <<< "$1"; read -ra b <<< "$2"
  for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
    local x="${a[i]:-0}" y="${b[i]:-0}"
    x="${x%%[!0-9]*}"; y="${y%%[!0-9]*}"
    if ((10#${x:-0} < 10#${y:-0})); then return 0; fi  # passes: a comparison answers yes
    if ((10#${x:-0} > 10#${y:-0})); then return 1; fi
  done
  return 1
}

# A proposal below its pin is never written: the pin stays and one line says so.
# A leading v (as in v1.2.3) is stripped for the compare only, since version_lt
# reads "v1" as zero.
newer_than_pin() {  # tool pin latest -> true when latest is not below pin
  if version_lt "${3#v}" "${2#v}"; then
    echo "$1: pinned $2, upstream answers $3, which is lower: the pin is left"
    return 1
  fi
  return 0  # passes: the answer is not lower than the pin
}

set_kv() {  # KEY value file — replace the KEY="old" line with KEY="new"
  # versions.env is sourced, so a value is executed on read. Validate the shape
  # before writing (version, 64-hex sha or 40-hex commit id) so a malformed
  # upstream string can't be persisted and run.
  case "$1" in
    *SHA256*)  printf '%s' "$2" | grep -E '^[0-9a-f]{64}$' >/dev/null \
                 || { echo "set_kv: refusing non-sha256 for $1: '$2'" >&2; return 1; } ;;
    *VERSION*) printf '%s' "$2" | grep -E '^[A-Za-z0-9._+-]+$' >/dev/null \
                 || { echo "set_kv: refusing malformed version for $1: '$2'" >&2; return 1; } ;;
    GLIBC_REF) printf '%s' "$2" | grep -E '^glibc-[0-9]+\.[0-9]+$' >/dev/null \
                 || { echo "set_kv: refusing non-glibc-tag for $1: '$2'" >&2; return 1; } ;;
    *_REF)     printf '%s' "$2" | grep -E '^[0-9a-f]{40}$' >/dev/null \
                 || { echo "set_kv: refusing non-commit-id for $1: '$2'" >&2; return 1; } ;;
    *)         echo "set_kv: unknown key shape '$1' (expect *_VERSION, *_SHA256_* or *_REF)" >&2; return 1 ;;
  esac
  # The value travels via the environment — not a sed replacement, not awk -v —
  # so a |, &, or backslash in it stays literal data (sed's replacement string
  # and awk's -v both interpret those). tmp+mv leaves the file intact if awk
  # ever fails mid-write.
  local tmp="$3.tmp"
  if sk_key="$1" sk_val="$2" awk '
        BEGIN { k = ENVIRON["sk_key"]; v = ENVIRON["sk_val"] }
        $0 ~ "^" k "=" { print k "=\"" v "\""; next }
        { print }
      ' "$3" > "$tmp"; then
    mv "$tmp" "$3"
  else
    rm -f "$tmp"
    return 1
  fi
}

# Mozilla publishes every file's digest in the release's SHA256SUMS. A bump
# takes a digest only when the file's own hash agrees with it.
sums_digest() {  # sums-text name -> the digest of that exact file name, or empty
  printf '%s\n' "$1" | awk -v n="$2" '{ d = $1; $1 = ""; sub(/^ +/, ""); if ($0 == n && !s) { print d; s = 1 } }'
}
