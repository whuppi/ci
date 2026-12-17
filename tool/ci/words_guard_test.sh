#!/usr/bin/env bash
# Tests: tool/words_guard.sh
# Proves tool/words_guard.sh offline: each case is a throwaway tree, and the
# guard must pass, fail or reject it as the case says. Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
guard="$here/tool/words_guard.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

tab=$(printf '\t')
cat > "$dir/small.tsv" <<EOF
# a small table
\\btiers?\\b${tab}a row class
\\bbest[- ]effort\\b${tab}unsupported
EOF

# expect <exit code> <name> <output must contain, or empty> <guard args...>
expect() {
  local want="$1" name="$2" needle="$3" got=0
  shift 3
  bash "$guard" "$@" > "$dir/out" 2> "$dir/err" || got=$?
  if [ "$got" != "$want" ]; then
    echo "FAIL: $name: wanted exit $want, got $got" >&2
    sed 's/^/     /' "$dir/out" "$dir/err" >&2
    exit 1
  elif [ -n "$needle" ] && ! grep -F -- "$needle" "$dir/out" > /dev/null; then
    echo "FAIL: $name: output lacks: $needle" >&2
    sed 's/^/     /' "$dir/out" >&2
    exit 1
  else
    echo "ok: $name"
  fi
}

mkdir -p "$dir/t/vendor" "$dir/t/third_party" "$dir/t/.dart_tool" "$dir/t/tool"
cd "$dir/t"

printf 'A line.\nThis is a Tier list.\n' > a.md
expect 1 "a hit in markdown names file, line, text and the word to say" \
  'a.md:2: "Tier": say a row class' --table "$dir/small.tsv" a.md

printf '# a best-effort row\nx=tier\n' > b.sh
expect 1 "a hit in a shell comment" \
  'b.sh:1: "best-effort": say unsupported' --table "$dir/small.tsv" b.sh

printf 'tiers=1\nx=2 # fine\n' > c.sh
expect 0 "the same word in shell code is not a hit" "" --table "$dir/small.tsv" c.sh

printf 'final tier = 1; // a tier here\n' > d.dart
expect 1 "a hit in a dart comment" 'd.dart:1: "tier"' --table "$dir/small.tsv" d.dart

printf 'final tier = 1;\n' > e.dart
expect 0 "the same word in dart code is not a hit" "" --table "$dir/small.tsv" e.dart

printf 'tier: 1\n# a tier\n' > f.yml
expect 1 "a hit in a yaml comment, not in a yaml key" 'f.yml:2:' --table "$dir/small.tsv" f.yml

printf 'Old tier list. words-ok: quoting the old name\n' > g.md
expect 0 "a words-ok line with a reason is skipped" "" --table "$dir/small.tsv" g.md

printf 'A tier. words-ok:\n' > h.md
expect 1 "a words-ok marker without a reason is not skipped" "" --table "$dir/small.tsv" h.md

printf 'The tier.\n' > CHANGELOG.md
printf 'The tier.\n' > CHANGELOG.pre.md
printf 'The tier.\n' > vendor/x.md
printf 'The tier.\n' > third_party/x.md
printf 'The tier.\n' > .dart_tool/x.md
printf 'tier\tsay\n' > tool/words.tsv
expect 0 "changelogs, vendor, third_party, .dart_tool and the table are never checked" "" \
  --table "$dir/small.tsv" \
  CHANGELOG.md CHANGELOG.pre.md vendor/x.md third_party/x.md .dart_tool/x.md tool/words.tsv

printf 'A browser engine and Blink, a browser engine.\n' > j.md
expect 0 "browser engine passes" "" j.md
printf 'The js engine.\n' > k.md
expect 1 "js engine fails" 'k.md:1: "js engine"' k.md
printf 'The JavaScript engines and the rendering engine.\n' > l.md
expect 1 "javascript engine and rendering engine fail" '"rendering engine"' l.md

printf 'one column only\n' > bad1.tsv
expect 2 "a row without two columns exits 2" "" --table "$dir/bad1.tsv" a.md
printf 'one\tsay\textra\n' > bad3.tsv
expect 2 "a row with a third column exits 2, the column is gone" "" --table "$dir/bad3.tsv" a.md
printf '(unclosed\tsay\n' > bad2.tsv
expect 2 "an invalid expression exits 2" "" --table "$dir/bad2.tsv" a.md

# Text a person reads inside code: a YAML description or name, an ::error:: line.
printf 'inputs:\n  x:\n    description: "A tier of rows"\n' > n1.yml
expect 1 "a hit in a yaml description value" 'n1.yml:3: "tier"' --table "$dir/small.tsv" n1.yml

printf 'inputs:\n  x:\n    description: >\n      First line.\n      The tier is here.\n    required: true\n' > n2.yml
expect 1 "a hit in the lines of a block description" 'n2.yml:5: "tier"' --table "$dir/small.tsv" n2.yml

printf 'name: A tier action\nruns:\n  using: composite\n' > n3.yml
expect 1 "a hit in a yaml name value" 'n3.yml:1: "tier"' --table "$dir/small.tsv" n3.yml

printf 'steps:\n  - name: Run the tier\n    run: echo hi\n' > n4.yaml
expect 1 "a hit in a step name of a .yaml file" 'n4.yaml:2: "tier"' --table "$dir/small.tsv" n4.yaml

printf 'inputs:\n  x:\n    description: >\n      Fine.\n    default: tier\n    other: tier\n' > n5.yml
expect 0 "a word in a yaml value that is not a description or name is no hit" "" --table "$dir/small.tsv" n5.yml

printf 'inputs:\n  x:\n    description: >\n      Fine.\n    required: tier\n' > n6.yml
expect 0 "a block description ends at the next key" "" --table "$dir/small.tsv" n6.yml

printf 'echo "::error::the tier is wrong" >&2\n' > o1.sh
expect 1 "a hit in an ::error:: line of a script" 'o1.sh:1: "tier"' --table "$dir/small.tsv" o1.sh

printf 'printf "%%s\\n" "::warning::a best-effort row"\n' > o2.sh
expect 1 "a hit in a ::warning:: line of a script" 'o2.sh:1: "best-effort"' --table "$dir/small.tsv" o2.sh

printf 'echo "::notice::a tier"\n' > o3.sh
expect 1 "a hit in a ::notice:: line of a script" 'o3.sh:1: "tier"' --table "$dir/small.tsv" o3.sh

printf 'echo "the tier is wrong" >&2\ntier=1\n' > o4.sh
expect 0 "a plain echo and code in a script are no hit" "" --table "$dir/small.tsv" o4.sh

printf 'Nothing to see.\n' > m.md
expect 0 "no hit exits 0" "" m.md

# A package's own tool/words.tsv, when its repository has one, is read beside the table.
git init -q "$dir/p"
mkdir -p "$dir/p/tool"
printf 'pkg tier\tpackage say\n' > "$dir/p/tool/words.tsv"
printf 'The pkg tier.\n' > "$dir/p/doc.md"
cd "$dir/p"
expect 1 "a hit in the package's own table names the package's table's say" \
  'doc.md:1: "pkg tier": say package say' --table "$dir/small.tsv" doc.md
cd "$dir/t"

# A pattern in both tables is refused with exit 2, and the message names both files.
printf '\\btiers?\\b%spackage say\n' "$tab" > "$dir/p/tool/words.tsv"
cd "$dir/p"
got=0
bash "$guard" --table "$dir/small.tsv" doc.md > "$dir/out" 2> "$dir/err" || got=$?
if [ "$got" != 2 ] || ! grep -F 'small.tsv' "$dir/err" > /dev/null || ! grep -F 'tool/words.tsv' "$dir/err" > /dev/null; then
  echo "FAIL: a pattern in both tables: wanted exit 2 naming both files, got $got" >&2
  sed 's/^/     /' "$dir/err" >&2
  exit 1
fi
echo "ok: a pattern in both tables exits 2 and names both files"
cd "$dir/t"

# No path: the guard takes git ls-files of the repository it is run in.
git init -q "$dir/g"
cp "$guard" "$dir/small.tsv" "$dir/g/"
mv "$dir/g/small.tsv" "$dir/g/words.tsv"
printf 'The tier.\n' > "$dir/g/n.md"
git -C "$dir/g" add n.md
cd "$dir/g"
expect 1 "with no path it checks the tracked files, the table beside the script" 'n.md:1: "tier"'

# A named path the guard cannot read is refused with exit 2, naming it, never
# treated as an empty file.
expect_rc() {
  local want="$1" name="$2" needle="$3" got=0
  shift 3
  bash "$guard" "$@" > "$dir/out" 2> "$dir/err" || got=$?
  if [ "$got" != "$want" ] || ! grep -F -- "$needle" "$dir/err" > /dev/null; then
    echo "FAIL: $name: wanted exit $want naming '$needle', got $got" >&2
    sed 's/^/     /' "$dir/out" "$dir/err" >&2
    exit 1
  fi
  echo "ok: $name"
}
expect_rc 2 "a missing named file is refused with exit 2, naming it" "nope.md" --table "$dir/small.tsv" nope.md
expect_rc 2 "one argument holding two paths is refused with exit 2, naming it" "a.md nope.md" --table "$dir/small.tsv" "a.md nope.md"
expect_rc 2 "a missing --table file is refused with exit 2, naming it" "$dir/no-table.tsv" --table "$dir/no-table.tsv" a.md

echo "words_guard_test: all cases pass"
