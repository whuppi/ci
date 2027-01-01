# shellcheck shell=bash
# The `environments:` map of .github/reviews.yml: what it may hold, read one way
# by print_environments.sh, check_environments.sh and lint_workflows.sh.
# Source, don't execute. Needs yq and jq.
#
#   environments:
#     <name>: { reviewers: [<login> or <org>/<team-slug>, …], branches: [<pattern>, …], self_review: false }
#     <name>: { reviewers: none, why: "<one line>" }
#
# reviewers is one to six users or teams, or `none` with a why. branches limits
# which branches may deploy (all when absent). self_review (default true) says
# whether the person who started a run may approve it. Whether the production
# environment may say `none` depends on the repository's visibility, which this
# file does not know: check_environments.sh holds that.

# environments_stated <root>: the map as JSON on stdout, {} when the file or the
# map is absent. Each entry is normalized: reviewers is "none" or a list,
# branches is a list or null, self_review a boolean. A fault in the file prints
# one line a fault on stderr and returns 1.
environments_stated() {
  local file="$1/.github/reviews.yml" json faults
  if [ ! -f "$file" ]; then
    echo '{}'
    return 0  # passes: a repository with no reviews.yml states no environment, and every named one is then refused
  fi
  command -v yq > /dev/null 2>&1 || { echo "reading $file needs yq" >&2; return 1; }
  json="$(yq -o=json '.' "$file")" || { echo "$file does not parse" >&2; return 1; }
  faults="$(jq -r '
    def str: type == "string";
    (.environments // {}) as $envs
    | if ($envs | type) != "object" then "environments must be a map of environment names"
      else $envs | to_entries[] | .key as $n | .value as $v |
        (if ($n | test("^[A-Za-z0-9][A-Za-z0-9._-]*$")) then empty else "environment \"\($n)\": a name holds letters, digits, . _ and - only" end),
        (if ($v | type) != "object" then "environment \"\($n)\": the entry must be a map with reviewers"
         else
           (($v | keys) - ["reviewers", "why", "branches", "self_review"] | .[] | "environment \"\($n)\": unknown key \"\(.)\""),
           (if ($v | has("reviewers") | not) then "environment \"\($n)\": reviewers is required: one to six users or teams, or none with a why"
            elif $v.reviewers == "none" then
              (if ($v.why | str) and ($v.why | test("\\S")) and ($v.why | test("\n") | not) then empty
               else "environment \"\($n)\": reviewers: none needs a one-line why" end),
              (if ($v | has("self_review")) then "environment \"\($n)\": self_review has no meaning with reviewers: none" else empty end)
            elif ($v.reviewers | type) == "array" and ($v.reviewers | length) >= 1 and ($v.reviewers | length) <= 6
                 and all($v.reviewers[]; str and test("^[A-Za-z0-9][A-Za-z0-9-]*(/[A-Za-z0-9._-]+)?$"))
                 and (($v.reviewers | map(ascii_downcase) | unique | length) == ($v.reviewers | length)) then
              (if ($v | has("why")) then "environment \"\($n)\": why belongs to reviewers: none alone" else empty end)
            else "environment \"\($n)\": reviewers must be one to six different users or <org>/<team>, or none" end),
           (if ($v | has("branches") | not) then empty
            elif ($v.branches | type) == "array" and ($v.branches | length) >= 1
                 and all($v.branches[]; str and test("^[A-Za-z0-9._/*?\\[\\]-]+$")) then empty
            else "environment \"\($n)\": branches must be a list of branch patterns with no space or quote" end),
           (if ($v | has("self_review")) and (($v.self_review | type) != "boolean") then "environment \"\($n)\": self_review must be true or false" else empty end)
         end)
      end
  ' <<< "$json")" || { echo "$file does not hold a map" >&2; return 1; }
  if [ -n "$faults" ]; then
    printf '%s\n' "$faults" >&2
    return 1
  fi
  jq -c '
    (.environments // {}) | with_entries(.value |= {
      reviewers: .reviewers,
      why: (.why // null),
      branches: (.branches // null),
      self_review: (if has("self_review") then .self_review else true end)
    })
  ' <<< "$json"
}
