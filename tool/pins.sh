# shellcheck shell=bash
# ────────────────────────────────────────────────────────────────────
# pins.sh — read a pin file as defaults, the environment wins. Shared verbatim.
#
# Canonical: whuppi/ci/tool/pins.sh; a package's copy is taken verbatim from the tag it pins
# into each consumer's tool/. Edit the canonical + re-stamp — never a stamped
# copy. pr-checks fails a consumer PR whose stamped copy drifted.
#
# Source it, never run it:
#
#   . "$SCRIPT_DIR/pins.sh"
#   load_pins "$SCRIPT_DIR/versions.env"
#
# load_pins <file> reads every KEY="value" or KEY=value line (KEY is
# [A-Za-z_][A-Za-z0-9_]*; blank lines and # comments are skipped; one pair of
# double quotes is removed) and exports KEY only when the environment has no
# variable of that name. A variable set to the empty string counts as set, so
# `make platforms PANA_VERSION=1.2.3` beats the file. A value is taken as
# text and never evaluated, so `$(...)`, backticks and `$VAR` stay as written.
#
# Returns 1 with a message on stderr for a missing file, or for a line that
# is none of the forms above (`pins: <file>:<line>: not KEY=value`).
# ────────────────────────────────────────────────────────────────────

load_pins() {
  local file="${1:-}"
  if [ -z "$file" ] || [ ! -f "$file" ]; then
    echo "pins: ${file:-<no file>}: no such file" >&2
    return 1
  fi

  local line key value n=0
  local key_re='^([A-Za-z_][A-Za-z0-9_]*)=(.*)$'
  local blank_re='^[[:space:]]*(#.*)?$'
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line="${line%$'\r'}"
    if [[ "$line" =~ $blank_re ]]; then
      continue
    fi
    if [[ ! "$line" =~ $key_re ]]; then
      echo "pins: $file:$n: not KEY=value" >&2
      return 1
    fi
    key="${BASH_REMATCH[1]}"
    value="${BASH_REMATCH[2]}"
    if [ "${value:0:1}" = '"' ]; then
      if [ "${#value}" -lt 2 ] || [ "${value: -1}" != '"' ]; then
        echo "pins: $file:$n: not KEY=value" >&2
        return 1
      fi
      value="${value:1:${#value}-2}"
    fi
    if [ -z "${!key+x}" ]; then
      export "$key=$value"
    fi
  done < "$file"
}
