#!/usr/bin/env bash
# Makes a repository's labels equal to its label manifests, authoritatively.
#
# The labels every repository carries are tool/labels.json, from
# whuppi/ci; a repository's own few (a label of its domain) are
# .github/labels.extra.json, in the same shape. A name in both is the
# repository's. A label's colour is its kind's, from tool/labels_kinds.json,
# except a class, whose colour is computed here: the palette's colours that no
# kind uses, then each of them lightened by half toward white, taken in the
# order of the classes in the manifest. A label with a renamed_from is renamed
# in place when its old name exists and its new one does not, so it keeps its
# issues and pull requests; when both names exist, the old label's issues and
# pull requests move to the new one, each printed, and the old one is deleted.
# Missing labels are created, changed ones recoloured
# and redescribed, and any label the manifests do not list is deleted. A label
# the table refuses stops the sync before any call. A failed API call aborts
# the run: a sync that half-applies must be loud.
#
# Env: REPO  the repository, owner/name; GH_TOKEN is read by gh
# Overrides for the offline test (sync_labels_test.sh); their defaults are
# what a runner uses:
#   SYNC_LABELS_SHARED  the shared labels file   (default this repository's
#                       tool/labels.json, beside this script's folder)
#   SYNC_LABELS_KINDS   the kinds and the palette (default this repository's
#                       tool/labels_kinds.json, beside this script's folder)
#   SYNC_LABELS_EXTRA   the repository's own file, read in the folder the
#                       sync runs in (default .github/labels.extra.json,
#                       absent is empty)
# The two tables are whuppi/ci's: a package runs this script from ci's tree and
# holds no copy of them; only its own labels.extra.json is its own.
#
# Usage: REPO=whuppi/demo GH_TOKEN=... sync_labels.sh
set -euo pipefail

[ -n "${REPO:-}" ] || { echo "::error::sync-labels: REPO is not set" >&2; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"
shared="${SYNC_LABELS_SHARED:-$here/../labels.json}"
kinds="${SYNC_LABELS_KINDS:-$here/../labels_kinds.json}"
extra="${SYNC_LABELS_EXTRA:-.github/labels.extra.json}"
[ -f "$extra" ] || extra=/dev/null

# A repository's own file is in the table's order too (kind, then name), so a
# label added to it lands beside the ones that work like it.
if [ "$extra" != /dev/null ] && ! jq -e --slurpfile t "$kinds" -n --slurpfile l "$extra" '
  ($t[0].kinds | map({key: .kind, value: .order}) | from_entries) as $o
  | $l[0] == ($l[0] | sort_by([$o[.kind], .name]))' > /dev/null 2>&1; then
  echo "::error::sync-labels: $extra is not sorted by kind, then name" >&2
  exit 1
fi

manifest=$(mktemp)
computed=$(mktemp)
trap 'rm -f "$manifest" "$computed" "$computed.err"' EXIT
jq -s '(.[0] // []) as $shared | (.[1] // []) as $own | ($shared | map(select(.name as $n | ($own | map(.name) | index($n)) | not))) + $own' "$shared" "$extra" > "$manifest"

# tint <hex>: the colour half way from it to white, per channel, rounded down.
tint() {
  local hex="$1" out="" i v
  for i in 0 2 4; do
    v=$((16#${hex:$i:2}))
    out="$out$(printf '%02X' $((v + (255 - v) / 2)))"
  done
  printf '%s' "$out"
}

# The colours a class may take: the palette's colours no kind uses, then the
# same colours lightened, in the palette's order.
free="$(jq -r --slurpfile t "$kinds" -n '
  ($t[0].palette.colours | to_entries | map(.value)) as $p
  | ([$t[0].kinds[] | .colour | select(. != null)]) as $k
  | $p - $k | .[]')"
lighter=""
for c in $free; do lighter="$lighter $(tint "$c")"; done
candidates="$(for c in $free $lighter; do echo "$c"; done | jq -R . | jq -s -c .)"

# Every label gets its colour: a class's from the candidates in manifest order,
# any other from its kind. A label the table does not know, or that breaks its
# kind's rule, is refused, naming it.
if ! jq --slurpfile t "$kinds" --argjson cands "$candidates" '
  $t[0] as $t
  | ([.[] | select(.kind == "class") | .name]) as $classes
  | if ($classes | length) > ($cands | length) then
      error("there are \($classes | length) classes and \($cands | length) colours to give them")
    else . end
  | ($classes | to_entries | map({key: .value, value: $cands[.key]}) | from_entries) as $cc
  | map(. as $l
    | if ($t.kinds | map(.kind) | index($l.kind)) == null then
        error("label \($l.name) has no kind the table knows")
      elif $l.kind == "class" then
        if ($l | has("color")) then
          error("class \($l.name) carries a colour: a class takes its colour from the order of the classes")
        else $l + {color: $cc[$l.name]} end
      elif ($l | has("color")) then
        error("label \($l.name) is a \($l.kind): its colour comes from the kind, not the label")
      else $l + {color: ($t.kinds[] | select(.kind == $l.kind) | .colour)} end)
' "$manifest" > "$computed" 2> "$computed.err"; then
  echo "::error::sync-labels: the labels do not match the table: $(cat "$computed.err")" >&2
  exit 1
fi
mv "$computed" "$manifest"

# The GitHub-side limit on a description is 100 characters; GitHub refuses a
# longer one after the labels before it were written, so it stops here.
long="$(jq -r '.[] | select((.description // "") | length > 100) | .name' "$manifest")"
[ -z "$long" ] || { echo "::error::sync-labels: a description over GitHub's 100 characters: $(echo $long)" >&2; exit 1; }

# Renames: a label names its old name in renamed_from. Two labels that rename
# one name are refused before any call.
renames="$(jq -r '.[] | select(has("renamed_from")) | "\(.renamed_from)\t\(.name)"' "$manifest")"
if [ -n "$renames" ]; then
  dup="$(cut -f1 <<< "$renames" | sort | uniq -d)"
  [ -z "$dup" ] || { echo "::error::sync-labels: two labels rename $(echo $dup)" >&2; exit 1; }
fi

# Names GitHub currently has (paginated; our set fits one page).
existing="$(gh api --paginate "repos/$REPO/labels" --jq '.[].name')"

# move_labelled <old> <new>: every issue and pull request that carries old takes
# new instead, and each one moved is printed. The old label is then deleted by
# the deletion below, so no issue loses its label silently.
move_labelled() {
  local numbers n count=0
  numbers="$(gh api --paginate "repos/$REPO/issues?labels=$1&state=all&per_page=100" --jq '.[].number')" \
    || { echo "::error::sync-labels: the issues of $1 could not be listed" >&2; exit 1; }
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    gh api -X POST "repos/$REPO/issues/$n/labels" -f "labels[]=$2" --silent
    gh api -X DELETE "repos/$REPO/issues/$n/labels/$1" --silent
    echo "moved    #$n from $1 to $2"
    count=$((count + 1))
  done <<< "$numbers"
  echo "moved $count issues and pull requests from $1 to $2"
}

# A renamed label is renamed in place, so it keeps its issues and pull requests.
# A renamed_from that names no label GitHub has is a no-op. When the new name
# already exists too, the old label's issues and pull requests move to the new
# one first, and the old label is deleted below.
while IFS=$'\t' read -r old new; do
  [ -n "$old" ] || continue
  if printf '%s\n' "$existing" | grep -xF "$old" > /dev/null; then
    if printf '%s\n' "$existing" | grep -xF "$new" > /dev/null; then
      move_labelled "$old" "$new"
    else
      gh api -X PATCH "repos/$REPO/labels/$old" -f new_name="$new" --silent
      echo "renamed  $old to $new"
      existing="$(printf '%s\n' "$existing" | grep -vxF "$old" || true)
$new"
    fi
  fi
done <<< "$renames"

# Upsert every label the manifest declares.
n="$(jq 'length' "$manifest")"
i=0
while [ "$i" -lt "$n" ]; do
  name="$(jq -r ".[$i].name" "$manifest")"
  color="$(jq -r ".[$i].color" "$manifest")"
  desc="$(jq -r ".[$i].description" "$manifest")"
  if printf '%s\n' "$existing" | grep -xF "$name" > /dev/null; then
    gh api -X PATCH "repos/$REPO/labels/$name" \
      -f color="$color" -f description="$desc" --silent
    echo "updated  $name"
  else
    gh api -X POST "repos/$REPO/labels" \
      -f name="$name" -f color="$color" -f description="$desc" --silent
    echo "created  $name"
  fi
  i=$((i + 1))
done

# Authoritative: delete any label the manifest does not list.
wanted="$(jq -r '.[].name' "$manifest")"
while IFS= read -r name; do
  [ -n "$name" ] || continue
  if ! printf '%s\n' "$wanted" | grep -xF "$name" > /dev/null; then
    gh api -X DELETE "repos/$REPO/labels/$name" --silent
    echo "deleted  $name"
  fi
done < <(printf '%s\n' "$existing")
