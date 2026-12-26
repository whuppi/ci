#!/usr/bin/env bash
# Tests of check_make_args.sh: accepted words, refused words, and the read loop the
# composed run script uses to hand the words to make one by one.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1" >&2; shift; for l in "$@"; do echo "  $l"; done; exit 1; }

accept() { # name, text, expected file content (printf %b form)
  local out="$work/out.txt" want got
  rm -f "$out"
  if ! bash "$here/check_make_args.sh" "$2" "$out" 2>"$work/err.txt"; then
    bad "$1" "refused: $(cat "$work/err.txt")"; return  # passes: bad has printed the failure and exited
  fi
  want="$(printf '%b' "$3")"
  got="$(cat "$out")"
  if [ "$got" = "$want" ]; then ok "$1"; else bad "$1" "expected: $want" "got: $got"; fi
}
refuse() { # name, text
  local out="$work/out.txt" code=0 err
  rm -f "$out"
  bash "$here/check_make_args.sh" "$2" "$out" 2>"$work/err.txt" || code=$?
  err="$(cat "$work/err.txt")"
  if [ "$code" != 2 ]; then bad "$1" "exit $code, expected 2"
  elif [ -e "$out" ]; then bad "$1" "an output file was left"
  else
    case "$err" in
      'make-args: refused "'*'": only NAME=value with letters, digits and ._/:+,@%-') ok "$1" ;;
      *) bad "$1" "stderr: $err" ;;
    esac
  fi
}

accept "empty text writes an empty file" "" ""
accept "one pair" "BROWSER=firefox" "BROWSER=firefox"
accept "three pairs" "A=1 B=two C=3" "A=1\nB=two\nC=3"
accept "newline-separated pairs" "$(printf 'A=1\nB=2')" "A=1\nB=2"
accept "an empty value" "A=" "A="
accept "a leading underscore in the name" "_A1=x" "_A1=x"
accept "every allowed punctuation mark in a value" "V=a.b_c/d:e+f,g@h%i-j" "V=a.b_c/d:e+f,g@h%i-j"
accept "repeated spaces" "A=1    B=2" "A=1\nB=2"

refuse "a space inside quotes" 'A="x y"'
refuse "a semicolon" 'A=1;id'
refuse "a command substitution" 'A=$(x)'
refuse "a backtick" 'A=`x`'
refuse "a pipe" 'A=1|id'
refuse "a redirect" 'A=1>f'
refuse "a word with no equals sign" 'rm'
refuse "a name starting with a digit" '1A=x'
refuse "an injection after a newline" "$(printf 'A=1\nB=$(id)')"
refuse "an injection after a good word" 'A=1 ;id'
refuse "a tab inside a word" "$(printf 'A=1\tB=2')"
refuse "a glob character" 'A=*'

out="$work/out.txt"
rm -f "$out"
bash "$here/check_make_args.sh" 'A=1 B=;x' "$out" 2>/dev/null || true
if [ -e "$out" ]; then bad "no file after a refusal, even after good words"; else ok "no file after a refusal, even after good words"; fi

# The composed run script reads the file with this loop; the line must be the
# one compose.sh writes.
loop='while IFS= read -r line; do args+=("$line"); done < "$ARGS_FILE"'
call='make "$1" "${args[@]+"${args[@]}"}"'
if grep -qF -- "$loop" "$here/compose.sh" && grep -qF -- "$call" "$here/compose.sh"; then
  ok "compose.sh carries the read loop and the make call under test"
else
  bad "compose.sh carries the read loop and the make call under test"
fi

mkdir "$work/bin"
cat > "$work/bin/make" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do printf '[%s]\n' "$a"; done
STUB
chmod +x "$work/bin/make"
cat > "$work/run.sh" <<RUN
#!/usr/bin/env bash
set -uo pipefail
ARGS_FILE="$work/args.txt"
args=()
$loop
$call
RUN
runner() { # name, text, expected stub output (printf %b form)
  local got want
  bash "$here/check_make_args.sh" "$2" "$work/args.txt"
  got="$(PATH="$work/bin:$PATH" bash "$work/run.sh" test-web)"
  want="$(printf '%b' "$3")"
  if [ "$got" = "$want" ]; then ok "$1"; else bad "$1" "expected: $want" "got: $got"; fi
}
runner "the runner passes no extra word for empty args" "" "[test-web]"
runner "the runner passes each pair as its own word" "BROWSER=firefox VARIANT=private" "[test-web]\n[BROWSER=firefox]\n[VARIANT=private]"
runner "a comma-joined walk reaches make as one word" "RUNTIMES=15.2,15.4,15.5" "[test-web]\n[RUNTIMES=15.2,15.4,15.5]"

echo "check_make_args_test: all cases pass"