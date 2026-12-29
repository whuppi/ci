# Changelog standard

Lanes: a repository with one lane keeps its CHANGELOG.md alone, headings
`## X.Y.Z`. A package with a prerelease lane also keeps CHANGELOG.pre.md,
under the same rules. A release is cut from the top heading by the release
workflow; repositories pin an exact version tag.

THE RELEASED TAG IS THE FLOOR
  Before any edit, fetch the tags and read the changelog as it stands at
  the latest release tag; write the entry from the diff since that tag,
  never from memory. A heading that carries a tag keeps its FACTS: what
  shipped under it never changes, nothing is added to it but the
  migration-guide sentence (CONTENT RULES), and a bullet
  found there for code that came after the tag moves to the open heading.
  Its WORDING may be rewritten to this standard's shape at any time, with
  every fact intact, since the standard moves and the released text
  should read like the rest of the file.

VERSION NUMBERS ARE SEMVER — the bullets decide the number
  Write the entry FIRST, then read it back; the bullets dictate the bump:
  • Any **Breaking:** bullet → MAJOR. No exceptions — not "it's tiny",
    not "nobody uses that knob". Caret dependents (^X.Y.Z) auto-upgrade
    through minors and patches, so a breaking minor/patch ambushes them.
    Before 1.0, a breaking bullet bumps the MINOR instead.
  • Added / Changed capability → MINOR (PATCH before 1.0).
  • Only Fixed bullets → PATCH.
  If the heading you were about to write disagrees with its own bullets,
  the heading is wrong — renumber before merging. A higher number than the
  bullets ask for is a free choice; a lower one is refused.

ONE RULE FOR A DEV AND A STABLE RELEASE
  A dev release is a real release, for people who take new things early.
  No rule and no handling differs between the lanes.
  • Every release takes its three numbers by the bullets from the last
    published version of either lane. After 2.0.0-dev.0, fixes make
    2.0.1-dev.0 and a feature makes 2.1.0-dev.0.
  • A dev version ends in `-dev.0`, always. There is no `-dev.1`: the next
    dev release has a number of its own.
  • A stable release takes the three numbers of the newest dev release.
  • A pull request whose merge starts a release takes every row class, in
    either lane.
  `release.sh --check-versions` refuses a heading that breaks one of the
  number rules, at the pull request and again at the release. A repository
  with one lane counts from its last stable version.

ADDING A VERSION
  Add a heading at the TOP (newest first) of the right lane's file and
  write the summary. Exactly ONE new (untagged) version may sit at the
  top of each file — every heading BELOW it must already have its git tag
  (or a verified `release: no-tag` HTML-comment directive). `--check-versions`
  enforces this at PR + release time: a second un-released version is
  rejected, since it would collapse into the one release the merge cuts.
  Two untagged headings are merged into one before anything else: the
  higher number stays and absorbs the other's bullets in the order below.
  Versions, commit lists, tags, publishing — the release tooling owns all
  of it; you only write the human summary.

WHAT CUTS A RELEASE — a merge that ADDS a heading
  A push to the lane's branch starts the release only when it adds a
  version heading to the lane's file. Bullets added under the open
  heading release nothing. So work that lands over many pull requests
  keeps the ONE open heading, and each pull request adds its bullets to
  it; never open a second heading for the next piece of the same
  release. The pull request that first brings a heading starts that
  release when it merges (the tag and the GitHub release are made at
  once; the publish waits for approval).
  To bring a heading before its release should start, put the
  HTML-comment directive `release: hold` on a line of its own under it,
  written like the `release: no-tag` directive; it may give its reason
  after a colon, `release: hold: <reason>`, and no other form holds. A held heading starts
  nothing, on a merge or on a run by hand, and the pull request that
  removes the line starts the release.
  To release a heading that is already merged, has no tag and is not
  held, run the release workflow by hand: docs/UPDATING.md, "Cutting a
  release".

ENTRY SHAPE
  ## X.Y.Z
  <one prose lead paragraph — to frame a big release or signal "no
   behavior change", at most 80 words, then the migration-guide sentence
   when a Breaking bullet follows (CONTENT RULES, not counted); omit when
   the bullets speak for themselves>
  - **Action:** <a step every user must take, that no tool flags>  ← always first
  - **Breaking:** <what changed> → <migration step, INLINE>        ← then breaks
  - Added/Changed <capability or improvement>                     ← then improvements
  - Fixed <symptom> — <the fix, one clause> ([#N](issue-url) reported by [@user](abs-url))  ← fixes last

  Order IS the grouping — action → Breaking → added/changed → fixed. An
  action comes first because nothing reminds a user who skips it, while
  the analyzer finds every breaking change. No `###` subsections: bullet
  order carries the categories. Only Action and Breaking are bold-tagged;
  everything else is verb-led. Fixes start with "Fixed". No GitHub alert
  blocks (`> [!NOTE]`): the bold tags already carry the emphasis.

BULLET SHAPE — one change, one sentence
  A reader asks two things: does this touch me, and what do I change.
  Answer those and stop.
  • `<Verb> <what the reader sees changed> — <one clause: the fix or
    the why> (<issue credit>)`. A Fixed bullet names the symptom first,
    as the user met it (the error text, the wrong result), then the fix.
  • One sentence. A **Breaking** bullet may add a second: the migration.
    No trailing period.
  • Under 40 words is the target; 60 is the wall, 80 for a Breaking
    bullet whose migration is inline. `tool/check_changelog_shape.sh`
    counts, and `make test-guards` runs it.
  • The cause, the mechanism, the spec citation and the verdict belong in
    the PR, which the "Commits since" list under every entry already
    reaches. A bullet that explains why the bug existed is a PR body in
    the wrong file.
  • Short is not vague: "Fixed image optimization" is short and useless;
    the symptom and the change must both survive the cut.

CONTENT RULES (never change)
  • Migrate from the entry ALONE — breaking changes inline, old → new.
    (A reader may meet the entry without the guide: an offline copy, a
    diff, a release note.)
  • NEVER link a living doc (README, docs/*) — it rots when the doc moves
    on. The one doc an entry links is the migration guide, whose sections
    are never removed (a wall checks every anchor), on the default branch.
  • MIGRATION GUIDE — when the repo has docs/MIGRATION.md, every entry
    with a **Breaking:** bullet, released or open, has this sentence in its
    lead paragraph
    (the last sentence, when the lead has other prose; one paragraph,
    since a second is refused), linking the guide section for the release:
      Migrating from <previous>: the [migration guide](https://github.com/whuppi/ci/blob/<default branch>/docs/MIGRATION.md#from-<previous, dots removed>-to-<X.Y.Z, dots removed>) has the before and after code for every breaking change below.
    The bullets still carry the inline step (the entry alone must be
    enough when the link is offline); the guide holds the code. Write the
    guide's section in the same PR as the entry, never after. The genesis
    entry of a rewrite links the guide's direct jump from the old package.
  • Links point only at IMMUTABLE targets. Credit the issue and its
    reporter when a reported issue drove the change:
    ([#N](https://github.com/whuppi/ci/issues/N) reported by
    [@user](https://github.com/user)). No PR links in bullets: the release
    tooling appends a "Commits since" list with every PR number under
    each entry, so the trail exists without lengthening the line. A PR in
    another repository (a contributor's engine fix) may be linked as the
    credit, since no commit list here reaches it.
  • No capability inventories — "what's shipped" lives in README +
    docs/CAPABILITY_ROADMAP.md; the changelog says only what CHANGED.

LINKING THE STANDARD
  A changelog carries no copy of this document. Its title is followed by
  one line that links the standard at the whuppi/ci version the repository
  pins (the `@vX.Y.Z` its workflows name):
    The standard for this file: https://github.com/whuppi/ci/blob/vX.Y.Z/docs/CHANGELOG_STANDARD.md
  A pinned tag is an immutable target, as the content rules ask of every
  link. The whuppi/ci repository itself links its own copy of this document
  by its relative path.
