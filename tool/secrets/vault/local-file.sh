#!/usr/bin/env bash
# shellcheck shell=bash
# The local-file vault: every value in one plain-text file outside the repository,
# one line per key, `<key>=<value>`, where a key is <repository>/<env>/<NAME>. It
# is for a developer with no vault, so nobody is locked out; the tool says so each
# time it runs this adapter. Called as: local-file.sh get|set|list|rm <key|prefix>.
# A value holds no line break. Stdin carries a value on set, stdout on get.
set -euo pipefail
umask 077

command="${1:-}"
key="${2:-}"
data_home="${XDG_DATA_HOME:-$HOME/.local/share}/ci-secrets"
file="$data_home/${key%%/*}.env"

echo "local-file vault: values are plain text in $file" >&2
mkdir -p "$data_home"
touch "$file"

case "$command" in
  get)
    value=""
    found=0
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        "$key="*) value="${line#"$key="}"; found=1 ;;
      esac
    done < "$file"
    [ "$found" -eq 1 ] || { echo "local-file vault: no value for $key" >&2; exit 1; }
    printf '%s' "$value"
    ;;
  set)
    value="$(cat; printf x)"
    value="${value%x}"
    case "$value" in
      *$'\n'*) echo "local-file vault: a value holds a line break; it cannot be kept here" >&2; exit 1 ;;
    esac
    tmp="$(mktemp "$data_home/.write.XXXXXX")"
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        "$key="*) continue ;;
      esac
      printf '%s\n' "$line"
    done < "$file" > "$tmp"
    printf '%s=%s\n' "$key" "$value" >> "$tmp"
    mv "$tmp" "$file"
    ;;
  list)
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        "$key"*) printf '%s\n' "${line%%=*}" ;;
      esac
    done < "$file"
    ;;
  rm)
    tmp="$(mktemp "$data_home/.write.XXXXXX")"
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        "$key="*) continue ;;
      esac
      printf '%s\n' "$line"
    done < "$file" > "$tmp"
    mv "$tmp" "$file"
    ;;
  *)
    echo "local-file vault: unknown command '$command'; it is get, set, list or rm" >&2
    exit 2
    ;;
esac
