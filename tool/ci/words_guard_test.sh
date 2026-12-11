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
\\btiers?\\b${tab}a row class${tab}-
\\bbest[- ]effort\\b${tab}unsupported${tab}-
\\bwebonly\\b${tab}the web suite${tab}demo,other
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
  'a.md:2: "Tier": say a row class' --table "$dir/small.tsv" --repo demo a.md

printf '# a best-effort row\nx=tier\n' > b.sh
expect 1 "a hit in a shell comment" \
  'b.sh:1: "best-effort": say unsupported' --table "$dir/small.tsv" --repo demo b.sh

printf 'tiers=1\nx=2 # fine\n' > c.sh
expect 0 "the same word in shell code is not a hit" "" --table "$dir/small.tsv" --repo demo c.sh

printf 'final tier = 1; // a tier here\n' > d.dart
expect 1 "a hit in a dart comment" 'd.dart:1: "tier"' --table "$dir/small.tsv" --repo demo d.dart

printf 'final tier = 1;\n' > e.dart
expect 0 "the same word in dart code is not a hit" "" --table "$dir/small.tsv" --repo demo e.dart

printf 'tier: 1\n# a tier\n' > f.yml
expect 1 "a hit in a yaml comment, not in a yaml key" 'f.yml:2:' --table "$dir/small.tsv" --repo demo f.yml

printf 'Old tier list. words-ok: quoting the old name\n' > g.md
expect 0 "a words-ok line with a reason is skipped" "" --table "$dir/small.tsv" --repo demo g.md

printf 'A tier. words-ok:\n' > h.md
expect 1 "a words-ok marker without a reason is not skipped" "" --table "$dir/small.tsv" --repo demo h.md

printf 'The tier.\n' > CHANGELOG.md
printf 'The tier.\n' > CHANGELOG.pre.md
printf 'The tier.\n' > vendor/x.md
printf 'The tier.\n' > third_party/x.md
printf 'The tier.\n' > .dart_tool/x.md
printf 'tier\tsay\t-\n' > tool/words.tsv
expect 0 "changelogs, vendor, third_party, .dart_tool and the table are never checked" "" \
  --table "$dir/small.tsv" --repo demo \
  CHANGELOG.md CHANGELOG.pre.md vendor/x.md third_party/x.md .dart_tool/x.md tool/words.tsv

printf 'A webonly page.\n' > i.md
expect 0 "a row is skipped in a repository its except column names" "" \
  --table "$dir/small.tsv" --repo other i.md
expect 1 "the same row applies in another repository" 'i.md:1: "webonly"' \
  --table "$dir/small.tsv" --repo elsewhere i.md

printf 'A browser engine and Blink, a browser engine.\n' > j.md
expect 0 "browser engine passes" "" --repo demo j.md
printf 'The js engine.\n' > k.md
expect 1 "js engine fails" 'k.md:1: "js engine"' --repo demo k.md
printf 'The JavaScript engines and the rendering engine.\n' > l.md
expect 1 "javascript engine and rendering engine fail" '"rendering engine"' --repo demo l.md

printf 'two columns only\tsay\n' > bad1.tsv
expect 2 "a row without three columns exits 2" "" --table "$dir/bad1.tsv" --repo demo a.md
printf '(unclosed\tsay\t-\n' > bad2.tsv
expect 2 "an invalid expression exits 2" "" --table "$dir/bad2.tsv" --repo demo a.md

# Text a person reads inside code: a YAML description or name, an ::error:: line.
printf 'inputs:\n  x:\n    description: "A tier of rows"\n' > n1.yml
expect 1 "a hit in a yaml description value" 'n1.yml:3: "tier"' --table "$dir/small.tsv" --repo demo n1.yml

printf 'inputs:\n  x:\n    description: >\n      First line.\n      The tier is here.\n    required: true\n' > n2.yml
expect 1 "a hit in the lines of a block description" 'n2.yml:5: "tier"' --table "$dir/small.tsv" --repo demo n2.yml

printf 'name: A tier action\nruns:\n  using: composite\n' > n3.yml
expect 1 "a hit in a yaml name value" 'n3.yml:1: "tier"' --table "$dir/small.tsv" --repo demo n3.yml

printf 'steps:\n  - name: Run the tier\n    run: echo hi\n' > n4.yaml
expect 1 "a hit in a step name of a .yaml file" 'n4.yaml:2: "tier"' --table "$dir/small.tsv" --repo demo n4.yaml

printf 'inputs:\n  x:\n    description: >\n      Fine.\n    default: tier\n    other: tier\n' > n5.yml
expect 0 "a word in a yaml value that is not a description or name is no hit" "" --table "$dir/small.tsv" --repo demo n5.yml

printf 'inputs:\n  x:\n    description: >\n      Fine.\n    required: tier\n' > n6.yml
expect 0 "a block description ends at the next key" "" --table "$dir/small.tsv" --repo demo n6.yml

printf 'echo "::error::the tier is wrong" >&2\n' > o1.sh
expect 1 "a hit in an ::error:: line of a script" 'o1.sh:1: "tier"' --table "$dir/small.tsv" --repo demo o1.sh

printf 'printf "%%s\\n" "::warning::a best-effort row"\n' > o2.sh
expect 1 "a hit in a ::warning:: line of a script" 'o2.sh:1: "best-effort"' --table "$dir/small.tsv" --repo demo o2.sh

printf 'echo "::notice::a tier"\n' > o3.sh
expect 1 "a hit in a ::notice:: line of a script" 'o3.sh:1: "tier"' --table "$dir/small.tsv" --repo demo o3.sh

printf 'echo "the tier is wrong" >&2\ntier=1\n' > o4.sh
expect 0 "a plain echo and code in a script are no hit" "" --table "$dir/small.tsv" --repo demo o4.sh

printf 'Nothing to see.\n' > m.md
expect 0 "no hit exits 0" "" --repo demo m.md

# No path: the guard takes git ls-files of the repository it is run in.
git init -q "$dir/g"
cp "$guard" "$dir/small.tsv" "$dir/g/"
mv "$dir/g/small.tsv" "$dir/g/words.tsv"
printf 'The tier.\n' > "$dir/g/n.md"
git -C "$dir/g" add n.md
cd "$dir/g"
expect 1 "with no path it checks the tracked files, the table beside the script" 'n.md:1: "tier"'

echo "words_guard_test: all cases pass"
