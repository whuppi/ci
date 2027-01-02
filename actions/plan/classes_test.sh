#!/usr/bin/env bash
# Tests of classes.sh: run it with fixed inputs and compare the printed
# JSON array and the exit code. Offline; needs jq.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Whether a merge starts a release is starts_release.sh's to say, which has a test of its
# own; here a stub says it: the version in RELEASE, or that it cannot tell.
stub="$(mktemp)"
printf '#!/usr/bin/env bash\n[ "${RELEASE:-}" != unknown ] || { echo "no remote" >&2; exit 1; }\nprintf "%%s" "${RELEASE:-}"\n' > "$stub"
trap 'rm -f "$stub"' EXIT
# check <name> <expected classes, or "error"> VAR=value...
check() {
  local name="$1" want="$2" out code=0
  shift 2
  out="$(env -i PATH="$PATH" PLAN_STARTS_RELEASE="$stub" "$@" bash "$here/classes.sh" 2>/dev/null)" || code=$?
  if [ "$want" = error ]; then
    if [ "$code" = 1 ]; then echo "ok: $name"; else echo "FAIL: $name: exit $code, expected 1" >&2; exit 1; fi
    return  # passes: an expected refusal was checked above, which exits 1 when it differs
  fi
  if [ "$code" = 0 ] && [ "$out" = "$want" ]; then echo "ok: $name"
  else echo "FAIL: $name: exit $code, got \"$out\", expected \"$want\"" >&2; exit 1; fi
}
# said <name> <expected text> VAR=value...: the output holds the text.
said() {
  local name="$1" text="$2" out
  shift 2
  out="$(env -i PATH="$PATH" PLAN_STARTS_RELEASE="$stub" "$@" bash "$here/classes.sh" 2>&1 || true)"
  if grep -qF -- "$text" <<< "$out"; then echo "ok: $name"; else echo "FAIL: $name: no \"$text\" in: $out" >&2; exit 1; fi
}

# flagged <name> <expected unread> VAR=value...: the unread result.
flagged() { result_is unread "$@"; }

# result_is <result> <name> <expected value> VAR=value...
result_is() {
  local result="$1" name="$2" want="$3" file got
  shift
  shift 2
  file="$(mktemp)"
  env -i PATH="$PATH" PLAN_STARTS_RELEASE="$stub" RESULT_FILE="$file" "$@" bash "$here/classes.sh" > /dev/null 2>&1 || true
  got="$(sed -n "s/^$result=//p" "$file")"
  rm -f "$file"
  if [ "$got" = "$want" ]; then echo "ok: $name"; else echo "FAIL: $name: $result is \"$got\", expected \"$want\"" >&2; exit 1; fi
}

all='["base","portability","pairwise","ahead","sample"]'
common='["base","portability"]'

# One case per line of the rule.
check "manual run: every class" "$all" EVENT=workflow_dispatch
# No action takes fewer classes than the pull request's state asks for: the
# newest run's gate is the one GitHub reads.
for action in opened reopened edited; do
  check "a pull request to dev, $action: base and portability" "$common" EVENT=pull_request ACTION="$action" BASE_REF=dev
  check "a pull request to prod, $action: every class" "$all" EVENT=pull_request ACTION="$action" BASE_REF=prod
done
check "a synchronised pull request takes the usual classes" "$common" EVENT=pull_request ACTION=synchronize BASE_REF=dev
check "weekly schedule: base and portability" "$common" EVENT=schedule SCHEDULE="17 4 * * 1"
check "weekly schedule of another weekday" "$common" EVENT=schedule SCHEDULE="0 6 * * 6"
check "monthly schedule: every class" "$all" EVENT=schedule SCHEDULE="17 3 1 * *"
check "a schedule naming a day and a weekday is monthly" "$all" EVENT=schedule SCHEDULE="0 0 1 * 1"
check "a schedule with no cron string" "$all" EVENT=schedule
check "a schedule cron the rule does not know" "$all" EVENT=schedule SCHEDULE=@daily
check "pull request to prod: every class" "$all" EVENT=pull_request BASE_REF=prod
check "pull request to the named prod branch" "$all" EVENT=pull_request BASE_REF=release INPUTS_PROD_BRANCH=release
check "pull request to prod when prod is renamed" "$common" EVENT=pull_request BASE_REF=prod INPUTS_PROD_BRANCH=release
check "pull request to another branch" "$common" EVENT=pull_request BASE_REF=dev
check "push" "$common" EVENT=push BASE_REF=prod
check "merge_group" "$common" EVENT=merge_group
check "no environment at all" "$common"

# Labels.
check "label test-pairwise" '["base","portability","pairwise"]' EVENT=pull_request BASE_REF=dev LABELS='["test-pairwise"]'
check "label test-ahead" '["base","portability","ahead"]' EVENT=pull_request BASE_REF=dev LABELS='["test-ahead"]'
# LABELS is what the pull request has now, EVENT_LABELS what it had when the run was started.
check "a label that is not in the event and is on the pull request" "$all" EVENT=pull_request ACTION=opened BASE_REF=dev EVENT_LABELS='[]' LABELS='["test-all"]'
# a draft takes no class, whatever its base, labels or a re-run of it; "Ready for review" takes them
check "a draft into dev takes no class" '[]' EVENT=pull_request BASE_REF=dev DRAFT=true
check "a draft into prod takes no class" '[]' EVENT=pull_request BASE_REF=prod DRAFT=true
check "a draft with every label takes no class" '[]' EVENT=pull_request BASE_REF=dev DRAFT=true LABELS='["test-all"]'
check "a draft on the strangers' road takes no class" '[]' EVENT=pull_request_target BASE_REF=main DRAFT=true
check "a draft's run started again takes no class" '[]' EVENT=pull_request BASE_REF=dev DRAFT=true RUN_ATTEMPT=2
said "and one notice says what starts the rows" 'this pull request is a draft, so no row runs; "Ready for review" starts the rows' EVENT=pull_request BASE_REF=dev DRAFT=true
check "ready for review takes the classes of the pull request" "$common" EVENT=pull_request ACTION=ready_for_review BASE_REF=dev DRAFT=false
check "a schedule is no draft" "$common" EVENT=schedule SCHEDULE='17 4 * * 1' DRAFT=

new=(EVENT=pull_request ACTION=synchronize BASE_REF=dev)
check "new commits: a label from before them adds no class, since triage takes it off" "$common" "${new[@]}" EVENT_LABELS='["test-all"]' LABELS='["test-all"]'
said "and a notice says how to run its rows" "label test-all was added before these commits and is taken off" "${new[@]}" EVENT_LABELS='["test-all"]' LABELS='["test-all"]'
check "new commits: a label added after them counts" "$all" "${new[@]}" EVENT_LABELS='[]' LABELS='["test-all"]'
# A re-run keeps the old event, its action and its labels; by then triage has answered the push.
check "a re-run takes the same label when it was added again" "$all" "${new[@]}" RUN_ATTEMPT=2 EVENT_LABELS='["test-all"]' LABELS='["test-all"]'
check "a re-run without a label takes the usual classes" "$common" "${new[@]}" RUN_ATTEMPT=2 EVENT_LABELS='["test-all"]' LABELS='[]'

said "the notice names the test labels that were read" "::notice::run classes: test labels read from the pull request: test-ahead, test-pairwise. One that is added later counts from the next run on" EVENT=pull_request BASE_REF=dev LABELS='["bug","test-ahead","test-pairwise"]'
said "and says when there was none" "::notice::run classes: test labels read from the pull request: none." EVENT=pull_request BASE_REF=dev LABELS='["bug"]'

check "labels that could not be read: every class" "$all" EVENT=pull_request BASE_REF=dev LABELS='[]' LABELS_READ=false
said "and a notice says so" "::notice::run classes: could not read the labels of the pull request, so the run takes every class: a test label may be on it" EVENT=pull_request BASE_REF=dev LABELS='[]' LABELS_READ=false
check "a push has none to read" "$common" EVENT=push LABELS='[]' LABELS_READ=false
check "new commits to prod still take every class" "$all" EVENT=pull_request ACTION=synchronize BASE_REF=prod EVENT_LABELS='["test-pairwise"]' LABELS='["test-pairwise"]'
check "label test-all" "$all" EVENT=pull_request BASE_REF=dev LABELS='["test-all"]'
check "label test-sample" '["base","portability","sample"]' EVENT=pull_request BASE_REF=dev LABELS='["test-sample"]'
check "both labels together" '["base","portability","pairwise","ahead"]' EVENT=pull_request BASE_REF=dev LABELS='["test-ahead","test-pairwise"]'
check "test-all with another label" "$all" EVENT=pull_request BASE_REF=dev LABELS='["test-all","test-ahead"]'
check "other labels add nothing" "$common" EVENT=pull_request BASE_REF=dev LABELS='["bug","test-base"]'
check "label test-base adds the base rows only" "$common" EVENT=pull_request BASE_REF=dev LABELS='["test-base"]'
check "labels on a pull request to prod add nothing twice" "$all" EVENT=pull_request BASE_REF=prod LABELS='["test-all"]'
said "a label that changes no rows on prod says so" "::notice::run classes: label test-pairwise changes no rows on this run" EVENT=pull_request BASE_REF=prod LABELS='["test-pairwise"]'
said "a label on a push says it changes no rows" "label test-all changes no rows on this run: only a pull request's labels choose rows" EVENT=push LABELS='["test-all"]'
said "a label on a manual run says it changes no rows" "label test-pairwise changes no rows on this run" EVENT=workflow_dispatch LABELS='["test-pairwise"]'
lacks_said() {
  local name="$1" text="$2" out
  shift 2
  out="$(env -i PATH="$PATH" PLAN_STARTS_RELEASE="$stub" "$@" bash "$here/classes.sh" 2>&1 || true)"
  if grep -qF -- "$text" <<< "$out"; then echo "FAIL: $name: \"$text\" in: $out" >&2; exit 1; fi
  echo "ok: $name"
}
lacks_said "a label that adds rows says it changes no rows nothing" "changes no rows" EVENT=pull_request BASE_REF=dev LABELS='["test-pairwise"]'
said "test-base on a plain pull request changes no rows, its base is already taken" "label test-base changes no rows on this run" EVENT=pull_request BASE_REF=dev LABELS='["test-base"]'
check "an empty array" "$common" EVENT=pull_request BASE_REF=dev LABELS='[]'
check "empty labels" "$common" EVENT=pull_request BASE_REF=dev LABELS=
check "a label on a push is ignored" "$common" EVENT=push LABELS='["test-all"]'
check "a label on a weekly schedule changes nothing" "$common" EVENT=schedule SCHEDULE="17 4 * * 1" LABELS='["test-ahead"]'
check "a label on a monthly schedule changes nothing" "$all" EVENT=schedule LABELS='["test-ahead"]'
check "a label on a manual run changes nothing" "$all" EVENT=workflow_dispatch LABELS='["test-pairwise"]'

# Errors.
check "labels that are not JSON" error EVENT=pull_request LABELS='not json'
check "labels that are an object" error EVENT=pull_request LABELS='{"a":"b"}'
check "labels that are a text" error EVENT=pull_request LABELS='"test-all"'
check "labels with a number in the array" error EVENT=pull_request LABELS='["test-all",1]'
check "labels that are null mean no labels on a pull request" "$common" EVENT=pull_request BASE_REF=dev LABELS=null
check "labels that are null mean no labels on a push" "$common" EVENT=push LABELS=null
check "labels that are null mean no labels on a schedule" "$all" EVENT=schedule LABELS=null
check "bad labels are an error on a push too" error EVENT=push LABELS='[1]'
said "the labels error says what is wrong" "labels are not a JSON array of text" EVENT=pull_request LABELS='[1]'

# Unread: a stub gh applies the real --jq filter to pulls.json and records
# each call, so a case shows whether the listing ran.
dir="$(mktemp -d)"
trap 'rm -rf "$dir" "$stub"' EXIT
mkdir -p "$dir/bin"
cat > "$dir/bin/gh" <<EOF
#!/usr/bin/env bash
echo called >> "$dir/calls"
case "\$(cat "$dir/mode")" in
  fail) echo "gh: boom" >&2; exit 1 ;;
  hang) sleep 5 ;;
esac
filter="" paged=""
while [ "\$#" -gt 0 ]; do
  if [ "\$1" = --jq ]; then filter="\$2"; fi
  if [ "\$1" = --paginate ]; then paged=1; fi
  shift
done
if [ -n "\$paged" ]; then jq -r "\$filter" < "$dir/pulls.json"; exit; fi
[ "\$(cat "$dir/mode")" != no-count ] || { echo "gh: no count" >&2; exit 1; }
jq -r "\$filter" < "$dir/pull.json"
EOF
chmod +x "$dir/bin/gh"
PATH="$dir/bin:$PATH"

# pulls <json> <mode> [<changed files>]: the stub's pull request files and mode, and
# how many files GitHub says it changed (default: as many as it lists); forgets calls.
pulls() {
  echo "$1" > "$dir/pulls.json"
  printf '{"changed_files":%s}\n' "${3:-$(jq length <<< "$1")}" > "$dir/pull.json"
  echo "$2" > "$dir/mode"
  : > "$dir/calls"
}

# gh_called <name> <yes|no>: whether the stub gh ran since the last pulls call.
gh_called() {
  local got=no
  if [ -s "$dir/calls" ]; then got=yes; fi
  if [ "$got" = "$2" ]; then echo "ok: $1"; else echo "FAIL: $1: gh called $got, expected $2" >&2; exit 1; fi
}

unread=(UNREAD=$'*.md\nLICENSE' PULL_NUMBER=7 REPOSITORY=whuppi/ci GH_TOKEN=test)

pulls '[{"filename":"README.md"},{"filename":"LICENSE"}]' ok
check "every changed file unread keeps the classes, whose rows that keep the files run" "$common" "${unread[@]}" EVENT=pull_request BASE_REF=dev
gh_called "the listing ran for an unread pull request" yes
flagged "every changed file unread is unread" true "${unread[@]}" EVENT=pull_request BASE_REF=dev
said "the notice counts the unread files" "::notice::run classes: every changed file is unread (2 files), so only the rows that keep the unread files run" "${unread[@]}" EVENT=pull_request BASE_REF=dev
check "every changed file unread into prod takes every class" "$all" "${unread[@]}" EVENT=pull_request BASE_REF=prod
flagged "every changed file unread into prod is unread too" true "${unread[@]}" EVENT=pull_request BASE_REF=prod

pulls '[{"filename":"README.md"},{"filename":"LICENSE"}]' ok 3001
flagged "a listing shorter than the pull request is not unread" false "${unread[@]}" EVENT=pull_request BASE_REF=dev
said "a listing shorter than the pull request says so" "GitHub lists 2 of the 3001 files" "${unread[@]}" EVENT=pull_request BASE_REF=dev
pulls '[{"filename":"README.md"},{"filename":"LICENSE"}]' no-count
flagged "a pull request whose files cannot be counted is not unread" false "${unread[@]}" EVENT=pull_request BASE_REF=dev
check "and keeps its classes" "$common" "${unread[@]}" EVENT=pull_request BASE_REF=dev

pulls '[{"filename":"docs/a/b.md"}]' ok
flagged "a pattern without a slash matches at any depth" true UNREAD='*.md' PULL_NUMBER=7 REPOSITORY=whuppi/ci GH_TOKEN=test EVENT=pull_request BASE_REF=dev

pulls '[{"filename":"docs/a.md"},{"filename":"docs/b/c.txt"}]' ok
flagged "a folder pattern matches every file under it" true UNREAD='docs/' PULL_NUMBER=7 REPOSITORY=whuppi/ci GH_TOKEN=test EVENT=pull_request BASE_REF=dev

pulls '[{"filename":"keep.md"},{"filename":"other.md"}]' ok
flagged "a ! pattern keeps a file the pattern above removes" false UNREAD=$'*.md\n!keep.md' PULL_NUMBER=7 REPOSITORY=whuppi/ci GH_TOKEN=test EVENT=pull_request BASE_REF=dev

pulls '[{"filename":"README.md"},{"filename":"actions/x.sh"}]' ok
check "one file not unread keeps the classes" "$common" "${unread[@]}" EVENT=pull_request BASE_REF=dev
flagged "one file not unread is not unread" false "${unread[@]}" EVENT=pull_request BASE_REF=dev
gh_called "the listing ran when one file is not unread" yes

pulls '[{"filename":"docs/new.md","previous_filename":"src/old.dart"}]' ok
flagged "a renamed file whose old name is not unread is not unread" false "${unread[@]}" EVENT=pull_request BASE_REF=dev

pulls '[{"filename":"a.md","previous_filename":"b.md"}]' ok
flagged "a renamed file whose both names are unread is unread" true "${unread[@]}" EVENT=pull_request BASE_REF=dev

pulls '[]' ok
flagged "a pull request with no files is not unread" false "${unread[@]}" EVENT=pull_request BASE_REF=dev

pulls '[{"filename":"README.md"}]' ok
flagged "no UNREAD is not unread" false EVENT=pull_request BASE_REF=dev PULL_NUMBER=7 REPOSITORY=whuppi/ci GH_TOKEN=test
check "no UNREAD keeps the classes" '["base","portability"]' EVENT=pull_request BASE_REF=dev PULL_NUMBER=7 REPOSITORY=whuppi/ci GH_TOKEN=test
gh_called "no UNREAD never lists the files" no

pulls '[{"filename":"README.md"}]' ok
flagged "a push with UNREAD is not unread" false "${unread[@]}" EVENT=push
check "a push with UNREAD keeps the classes" '["base","portability"]' "${unread[@]}" EVENT=push
gh_called "a push never lists the files" no

pulls '[{"filename":"README.md"},{"filename":"LICENSE"}]' ok
flagged "a request label runs every row it names" false "${unread[@]}" EVENT=pull_request BASE_REF=dev LABELS='["test-pairwise"]'
check "a request label adds its class to an unread pull request" '["base","portability","pairwise"]' "${unread[@]}" EVENT=pull_request BASE_REF=dev LABELS='["test-pairwise"]'
said "the notice names the request label that ran the rows" "::notice::run classes: every changed file is unread (2 files); rows run because of test-pairwise" "${unread[@]}" EVENT=pull_request BASE_REF=dev LABELS='["test-pairwise"]'
check "test-base on an unread pull request runs the base rows" '["base","portability"]' "${unread[@]}" EVENT=pull_request BASE_REF=dev LABELS='["test-base"]'

flagged "text alone is not reduced when the labels could not be read" false "${unread[@]}" EVENT=pull_request BASE_REF=dev LABELS_READ=false

pulls '[{"filename":"README.md"}]' fail
flagged "a failed listing is never unread" false "${unread[@]}" EVENT=pull_request BASE_REF=dev
check "a failed listing keeps the classes" "$common" "${unread[@]}" EVENT=pull_request BASE_REF=dev
said "a failed listing is named" "::notice::run classes: could not list the files of pull request 7, so the run is not reduced" "${unread[@]}" EVENT=pull_request BASE_REF=dev
gh_called "the failed listing ran" yes

pulls '[{"filename":"axb"}]' ok
flagged "a dot in a pattern is a dot, not any character" false UNREAD='a.b' PULL_NUMBER=7 REPOSITORY=whuppi/ci GH_TOKEN=test EVENT=pull_request BASE_REF=dev

pulls '[{"filename":"ab.md"}]' ok
flagged "? matches one character" true UNREAD='a?.md' PULL_NUMBER=7 REPOSITORY=whuppi/ci GH_TOKEN=test EVENT=pull_request BASE_REF=dev

pulls '[{"filename":"a(c).md"}]' ok
flagged "a parenthesis in a pattern is literal" true UNREAD='a(c).md' PULL_NUMBER=7 REPOSITORY=whuppi/ci GH_TOKEN=test EVENT=pull_request BASE_REF=dev

pulls '[{"filename":"README.md"}]' hang
flagged "a listing that never ends is ended at the limit, and is not unread" false PLAN_FILES_LIMIT=1 "${unread[@]}" EVENT=pull_request BASE_REF=dev

# A pull request whose merge starts a release is tested the same in either lane.
pulls '[{"filename":"lib/a.dart"},{"filename":"CHANGELOG.pre.md"}]' ok
release=("${unread[@]}" EVENT=pull_request BASE_REF=dev RELEASE=2.1.0-dev.0)
check "a release into dev takes every class" "$all" "${release[@]}"
result_is release "the version is a result, for the notice" 2.1.0-dev.0 "${release[@]}"
check "a release into dev takes every class with no unread list too" "$all" EVENT=pull_request BASE_REF=dev RELEASE=2.1.0-dev.0
check "a release on new commits takes every class" "$all" "${release[@]}" ACTION=synchronize
result_is release "a pull request that starts none says none" "" "${unread[@]}" EVENT=pull_request BASE_REF=dev
check "a push is never asked" "$common" EVENT=push RELEASE=2.1.0-dev.0

pulls '[{"filename":"CHANGELOG.md"}]' ok
check "a release of unread files alone takes every class" "$all" "${release[@]}"
flagged "and is not reduced" false "${release[@]}"
check "a repository that reduces its releases keeps the usual classes" "$common" "${release[@]}" UNREAD_AT_RELEASE=reduce
flagged "and takes the rows that keep the unread files" true "${release[@]}" UNREAD_AT_RELEASE=reduce
result_is release "and names no release, since it is not tested as one" "" "${release[@]}" UNREAD_AT_RELEASE=reduce
pulls '[{"filename":"CHANGELOG.md"},{"filename":"actions/x.sh"}]' ok
check "it reduces text alone: a release with code takes every class there too" "$all" "${release[@]}" UNREAD_AT_RELEASE=reduce
check "a word that is neither rows nor reduce is an error" error "${release[@]}" UNREAD_AT_RELEASE=maybe

pulls '[{"filename":"README.md"}]' ok
check "when it cannot be told, the run takes every class" "$all" "${unread[@]}" EVENT=pull_request BASE_REF=dev RELEASE=unknown
flagged "and is not reduced then" false "${unread[@]}" EVENT=pull_request BASE_REF=dev RELEASE=unknown
said "and a notice says so" "::notice::run classes: could not tell whether the merge starts a release, so the run takes every class" "${unread[@]}" EVENT=pull_request BASE_REF=dev RELEASE=unknown

echo "classes_test: all cases pass"
