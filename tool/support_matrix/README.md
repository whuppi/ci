# The support tool

## 1. What it is

A package writes one model of what it supports, in `tool/support.yaml`. The tool computes every combination of choices that model allows, places the CI rows on them, and gives each cell a verdict. It fails on a cell that has no verdict, on a rule that judges nothing, and on a generated block or file that differs from what the model yields. It also writes those blocks and files, so no one edits them by hand.

The tool is a Dart program, `tool/support_matrix/bin/support_matrix.dart`. It carries its own `pubspec.yaml`, so the package that uses it adds no dependency.

One way to run it, from the package root: `bash tool/ci_tool.sh tool/support_matrix/support.sh <command>`. The entry, `support.sh`, runs the program from its own folder, fetches its packages with `pub get` when they are missing, honours `DART` and keeps the exit code. Every command in this page is written that way.

All paths in this page are relative to the folder where you run the tool, which is the package root.

## 2. A small complete model

This model has one world, `native`. It is the file `tool/support.yaml`, 34 lines:

```yaml
generated: [checks.yml, ci.yml, Makefile]
row_steps: row-steps.yml

runners:
  ubuntu-24.04: { title: ubuntu-x64,  at: { system: linux } }
  macos-15:     { title: macos-arm64, at: { system: macos } }

unread: ['docs/']

checks:
  lint-shell:  { group: static, title: Shell lint, kind: lint, subject: source, timeout_minutes: 10 }
  test-unit:   { group: pkg, title: Unit, world: native, kind: test, subject: product, timeout_minutes: 20 }
  test-stress: { group: pkg, title: Stress, world: native, kind: test, subject: product, timeout_minutes: 60, not_in_check: "it takes an hour" }
  test-device: { local: "needs a phone the developer plugs in", kind: test, subject: product }

worlds:
  native:
    view: [system]
    factors:
      check:  { from: check }
      system: { from: runner, values: [linux, macos, windows] }
      sdk:    { arg: DART_SDK, values: [pinned, floor] }
    never:
      - { at: { check: test-stress, sdk: floor }, why: "the stress test needs the pinned SDK" }
    verdicts:
      - { at: { system: windows }, verdict: argued, why: "the code calls no Windows API", rests_on: { system: linux } }
      - { at: { check: test-stress, system: macos }, verdict: argued, why: "the stress test uses no macOS API", rests_on: { system: linux } }

rows:
  - { cell: native/test-unit/linux/pinned,    runner: ubuntu-24.04 }
  - { cell: native/test-unit/macos/pinned,    runner: macos-15 }
  - { cell: native/test-unit/linux/floor,     runner: ubuntu-24.04, timeout_minutes: 25 }
  - { cell: native/test-unit/macos/floor,     runner: macos-15 }
  - { cell: native/test-stress/linux/pinned,  runner: ubuntu-24.04 }
```

The `row_steps` file, `row-steps.yml`, holds the steps every rows job runs. Each rows job sets `env: { CI_ROW: "${{ toJSON(matrix) }}" }`, and the steps read the row from it: `row: ${{ env.CI_ROW }}`, `fromJSON(env.CI_ROW).make`. The three generated files need marker lines. `checks.yml` has the block `rows`, which holds the whole rows jobs, and the block `gate-needs` inside its gate job; `ci.yml` has the block `fast`, and `Makefile` has the block `make-check`:

```yaml
jobs:
# support:begin rows
# support:end rows
  gate:
    name: "gate: Checks${{ github.event.pull_request.draft && ', a draft: no row ran' || (github.base_ref && format(' into {0}', github.base_ref) || '') }}"
    if: always()
    runs-on: ubuntu-24.04
    steps:
      - run: true
    # support:begin gate-needs
    # support:end gate-needs
```

```yaml
# support:begin fast
# support:end fast
```

```make
# support:begin make-check
# support:end make-check
```

`write` fills them, and writes the plan table `tool/support.plan.json` and `tool/unread.txt` beside the model. After it, `check` prints:

```text
support: native: 12 combinations, 9 exist: tested 5, argued 4
support: ok
```

How to read it:

- A **world** is one space of choices. A **factor** is one axis of it, and a **value** is one choice on an axis. The world `native` has three factors: `check`, `system` and `sdk`. The first value of a factor is its base choice.
- A **combination** is one value for every factor. The world has 2 checks × 3 systems × 2 SDKs = 12 combinations. A **cell** is a combination that can exist. The `never` entry removes the three combinations of `test-stress` on `floor`, so 9 cells are left. A cell has an id: the world name and its values in factor order, joined by `/`, such as `native/test-unit/linux/floor`.
- A **check** is a `make` target, with the `kind` of what it proves and the `subject` it examines (section 4). `lint-shell` has no world, so it has no cells. `test-device` is `local`: it runs on a developer's machine only, so it has no row and no cell.
- A **row** is one CI job: a cell and the runner it runs on. Five rows sit on five cells, and those five cells get the verdict `tested`.
- A **rule** is a hand-written verdict for a region of cells, here the entries under `verdicts`. The first rule judges the three cells on `windows`, the second the one cell of `test-stress` on `macos`. Together they give four cells the verdict `argued`.
- The factor `system` comes `from: runner`: its value is a property of the runner that runs the row. The factor `sdk` has an `arg`: a row off the base choice passes `DART_SDK=floor` to `make`.
- `not_in_check` keeps `test-stress` out of the `check:` line of the Makefile, and out of the `fast` block, because it takes an hour.

The following sections define the other words the model uses: range, claim, seam, exception, lock.

## 3. The commands

Every command takes `--model PATH` (default `tool/support.yaml`). Every command accepts `--no-cache`, which only `lock` and `check` use: they scan again and run the scanner from its source instead of reading the cached scan. Section 7 says what a scan is.

Exit codes: 0 is clean. 1 means the tool found problems. 2 means a usage error, a model or file the tool cannot read, or a scanner that failed. On a usage error the tool prints its one-line usage after the message. Problems go to standard error as `ERROR <name>: <message>`, at most 20 per name and then `ERROR <name>: and N more`. Section 5 lists the names.

Every output below came from the model above, or from the fixture of the tool's tests where the model has no ranges, seams or lock.

### check

`check` reads the model, its `values_from` table files, the lock (when the model has ranges or seams), the scan of the seam folders (when the model has seams), the generated files, the document and the probe file. It writes nothing. It prints one summary line per world on standard output, then the problems, then `support: ok` (exit 0) or `support: FAIL (N problems)` (exit 1).

```text
support: native: 12 combinations, 9 exist: tested 5, argued 4
ERROR stale-block: ci.yml: fast
support: FAIL (1 problems)
```

That was a hand edit of one line inside the block `fast`. The scanner failing makes `check` exit 2 with `support: the scanner failed (exit N)`.

### write

`write` rewrites every block of every file in `generated`, the plan table `tool/support.plan.json`, `tool/unread.txt`, and the files `doc` and `probe` when the model names them. It prints the path of each file it changed, one per line, and exits 0. A second run prints nothing. When the lock is stale or missing, or deriving the rows or the blocks raised a problem, it prints the problems and `support: nothing written (N problems)` and exits 1. It never writes the lock, and it does not refuse a model for cells that have no verdict or for a proof problem: those files are written anyway, and `check` reports them.

```text
$ bash tool/ci_tool.sh tool/support_matrix/support.sh write
checks.yml
ci.yml
Makefile
tool/support.plan.json
tool/unread.txt
```

### rows

`rows` prints one line per CI row, in the order of `rows` in the model, with these columns joined by ` | `: name, row class, runner key, check, arguments (`-` when none), row keys (`-` when none), timeout in minutes, and the ids of the cells the row sits on (a walk row lists its cells joined by commas). It exits 1 when deriving the rows raised a problem, and 0 otherwise.

```text
pkg: Unit (ubuntu-x64) | base | ubuntu-24.04 | test-unit | - | - | 20 | native/test-unit/linux/pinned
pkg: Unit (macos-arm64) [portability] | portability | macos-15 | test-unit | - | - | 20 | native/test-unit/macos/pinned
pkg: Unit floor (ubuntu-x64) | base | ubuntu-24.04 | test-unit | DART_SDK=floor | - | 25 | native/test-unit/linux/floor
pkg: Unit floor (macos-arm64) [portability] | portability | macos-15 | test-unit | DART_SDK=floor | - | 20 | native/test-unit/macos/floor
pkg: Stress (ubuntu-x64) | base | ubuntu-24.04 | test-stress | - | - | 60 | native/test-stress/linux/pinned
```

The row class is one of `base`, `portability`, `pairwise`, `ahead` and `sample`; section 4 explains how a row gets it.

### block NAME

`block NAME` prints one generated block, exactly as `write` would put it in a file. The names are `rows`, `runner-labels`, `fast`, `make-check`, `unread` for a model with an `unread` list and `readme` for a model with claims. It exits 1 when deriving or generating raised a problem (the block is printed first), and 2 for any other name.

```text
$ bash tool/ci_tool.sh tool/support_matrix/support.sh block fast
- { name: "Shell lint", make: lint-shell, unread: keep, timeout_minutes: 10 }
- { name: "Unit", make: test-unit, timeout_minutes: 20 }
```

### suggest WORLD

`suggest WORLD` prints the ids of cells to turn into rows, one per line, until every pair of values that some cell has is shown by a run cell. It picks greedily: each step takes the cell that meets the most pairs not yet shown, the first in cell order on a tie. It leaves out every cell that a rule already judges, and does not ask for a pair that only such cells have. It exits 2 when the model has no such world, 1 when the lock has a problem, and 0 otherwise.

On the model above it prints nothing: the rows and the rules judge every cell. After the row `native/test-unit/macos/floor` is deleted from the model, it prints the cell that row sat on:

```text
native/test-unit/macos/floor
```

### cell ID

`cell ID` prints how to run one cell: the `make` line, the runner values the cell needs, the row keys, and, when a factor has a range, the number its value stands for. It exits 1 when the id is no cell, when a `never` entry removes it (the message is `<id> does not exist: <why>`), when the lock has a problem, and when a template needs a number the range lacks (`no-number`).

```text
$ bash tool/ci_tool.sh tool/support_matrix/support.sh cell native/test-unit/linux/floor
make test-unit DART_SDK=floor
runner: system=linux
```

```text
$ bash tool/ci_tool.sh tool/support_matrix/support.sh cell native/test-stress/linux/floor
support: native/test-stress/linux/floor does not exist: the stress test needs the pinned SDK
```

On a model with ranges, the fixture's cell `app/test-example-android/linux/newest` prints three lines after the `make` line:

```text
make test-example-android
runner: host=linux
keys: android-emulator: true, api-level: 37
range: api=newest is 37 of "24 to 37"
```

### doc

`doc` prints the support document that `write` would put in the file named by `doc`, whatever the problems are, and exits 0. It exits 2 when the lock is missing, bad or stale. Section 8 describes the document.

### probe

`probe` prints the Dart file that `write` would put in the file named by `probe`. It exits 2 when the model has no `probe` (with the usage line), when the lock is missing, bad or stale, and when a call line cannot be put into the file (a `'`, a `\` or a `$` in it, or a `web name` that `names` lacks). Section 7 describes the file.

### lock

`lock [--flutter FILE --flutter-ref TEXT] [--bcd FILE] [--native FILE] [--system DIR]` writes the lock file named by the model's `lock` key, prints its path and exits 0. It creates the folder of that file when it is not there.

| Option | Meaning |
|---|---|
| `--flutter FILE` | Flutter's supported-platforms page, a Markdown file with `<PlatformCard ... />` cards. The tool reads the attributes `name`, `arch` and `supported` of each card. Needed only when a range has `flutter:`; give it with `--flutter-ref`, or neither. |
| `--flutter-ref TEXT` | The commit of Flutter's documentation the file comes from. The tool stores the text as it is. |
| `--bcd FILE` | The browser compat data, one JSON file. It must have `__meta.version`, which the tool stores as `sources.bcd`. Required when the model has `seams` and a range has `tracks: bcd/...`. |
| `--native FILE` | The table of native symbols. The default is `native_symbols.yaml` beside the model, in the package's own tree. A native call with no row for it is `unknown-symbol`, and the message names this file. |
| `--system DIR` | The folder of the vendor files that the android and linux floors are computed from: `bionic/<lib>.map.txt` and `bionic/<lib>.bp` (the vendor's `Android.bp`) for `libc`, `libm` and `libdl`, and `glibc/x86_64.abilist` and `glibc/aarch64.abilist`. Needed when a range tracks `native/android` or `native/linux` and a native call exists. `lock.sh` fills it from the pins below. The binding of each system to its reader, pin, folder and parts is `data/computed_systems.yaml`, read by the tool. |

`tool/support_matrix/lock.sh` runs this command with its files fetched for you. From the package root, `bash tool/support_matrix/lock.sh` reads four pins from `tool/versions.env`, downloads both files through `tool/fetch_verified.sh`, which refuses a file whose sha256 differs from its pin, and passes every argument of its own on to `lock`:

| Pin | Holds |
|---|---|
| `FLUTTER_PLATFORMS_REF` | A full commit id of `flutter/website`. The script fetches `sites/docs/src/content/reference/supported-platforms.md` at that commit. Leave it out when no range has `flutter:`; the script then fetches no Flutter file. |
| `FLUTTER_PLATFORMS_SHA256` | The sha256 of that file. |
| `MDN_BCD_VERSION` | A version of the npm package `@mdn/browser-compat-data`. Leave it out when no range tracks `bcd/...`; the script then passes no `--bcd`. |
| `MDN_BCD_SHA256` | The sha256 of that version's tarball. |
| `BIONIC_REF` | A full commit id of `platform/bionic`. Without it no bionic file is fetched and no android floor can be computed. |
| `BIONIC_LIBC_MAP_SHA256`, `BIONIC_LIBM_MAP_SHA256`, `BIONIC_LIBDL_MAP_SHA256` | The sha256 of each library's map file as the server sends it: googlesource serves the file as base64 text, which is pinned and then decoded. |
| `BIONIC_LIBC_BP_SHA256`, `BIONIC_LIBM_BP_SHA256`, `BIONIC_LIBDL_BP_SHA256` | The sha256 of each library's `Android.bp`, in the same base64 form. |
| `GLIBC_REF` | A glibc release tag, such as `glibc-2.41`, read from sourceware's `blob_plain` at that tag. |
| `GLIBC_X86_64_SHA256`, `GLIBC_AARCH64_SHA256` | The sha256 of each architecture's `libc.abilist`, raw bytes. |

A variable that is set in the environment wins over the file, so `MDN_BCD_VERSION=... MDN_BCD_SHA256=... bash tool/support_matrix/lock.sh` tries another version for one run. `DART` names the Dart command (default `dart`).

The android floor of a symbol is its `introduced=N` tag in the map file, else its block's tag, else the library's `first_version` in its `Android.bp`, which is how bionic's own `map_files.md` reads a symbol with no tag. The linux floor is the earlier `GLIBC_x.y` of the symbol in each architecture's abilist, the later of the two. A typed `android` or `linux` value in the symbol table is refused (`computed-system`): the number is computed, never typed.

When the model has `seams`, `lock` also runs the scanner, and with `seams` or `extra_calls` it resolves every call, the scanned lines and one line for each need. It exits 1 on a card the file lacks (`unknown-card`), a phrase with no number (`bad-phrase`), and any call it cannot resolve (`unmapped-name`, `unknown-symbol`, `no-data`, `unreadable-call`), and a row of the symbol table that no call uses (`stale-symbol`); it writes nothing then. It exits 2 when a `flutter:` range is given no `--flutter` and `--flutter-ref`, when only one of the two is given, when the `--bcd` a range needs is missing, when a named file does not exist, or when the scanner fails. The lock options (`--flutter`, `--flutter-ref`, `--bcd`, `--native`, `--system`) belong to `lock`: another command given one exits 2.

## 4. The model, key by key

The model is one YAML map. These are its top-level keys, in the order the parser lists them. `runners`, `checks` and `worlds` are required; every other key is optional. A key the parser does not list is refused.

A model the parser refuses stops the tool with exit 2. The message starts with the path of the key, for example `support: worlds.web.factors.browser.from: must be "check" or "runner", got "x"`. Three messages repeat everywhere, so the tables below do not repeat them:

- `<path>: is not a known key`: a key that the map does not accept.
- `<path>: is missing`: a required key.
- `<path>: must be a map`, `a list`, `text`, `a whole number` or `a single value`: a value of the wrong type. A single value is text, a number or `true`/`false`, read as its text, so `3.11` is a value.

Four kinds of text have a fixed shape:

| Kind | Rule |
|---|---|
| name | Letters, digits, `.`, `_` and `-`, starting with a letter or a digit. Range names, runner keys, check names, world names, factor names, value names, row keys and `arg` are names. |
| dotted number | Digits and dots, such as `15` or `15.6`. |
| safe text | No `"`, no `\`, no `#`, no control character, and no `{` or `}` except the templates `{floor}` and `{newest}`. The tool writes this text into generated files. |
| template | `{floor}` or `{newest}` in a safe text. Only a value title or a value row key of a factor with a `range` can hold one; elsewhere the message is `a template needs a range on the factor`. |

### roadmap

| Property | Value |
|---|---|
| Type | text, a path to a file |
| Default | none |
| Meaning | The roadmap file. A rule with `verdict: todo` names an item in `roadmap`, and the item must occur in this file. |
| Wrong value | A missing file is not an error by itself, but then every `todo` rule raises `todo-no-roadmap`. |

### generated

| Property | Value |
|---|---|
| Type | list of paths |
| Default | empty list |
| Meaning | The files that carry generated blocks. `check` and `write` rewrite the lines between the marker lines of each file. |
| Wrong value | A path that does not exist raises `missing-block`. A file with no marker raises `missing-block`. |

### lock

| Property | Value |
|---|---|
| Type | text, a path |
| Default | `tool/support.lock.json` |
| Meaning | The lock file. Section 6 says what it holds. |
| Wrong value | An empty text: `lock: is empty`. |

### doc

| Property | Value |
|---|---|
| Type | text, a path |
| Default | none: no document |
| Meaning | The generated support document. Section 8 describes it. |
| Wrong value | An empty text: `doc: is empty`. With `doc` set, every world needs a `view` or a factor that comes from the runner. |

### doc_link

A map, optional. It ends the `readme` block with a link to the `doc` file at the tag of the pubspec's version, so a README published at a version points at the page of that version.

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `repository` | text | no | The address `https://github.com/<owner>/<repo>`. Without it the tool reads `repository:` from `pubspec.yaml` in the current folder. `doc_link.repository: is empty` for an empty text. |

A trailing `/` and a trailing `.git` are removed, from either source. What is left must be `https://github.com/<owner>/<repo>`: `https`, the host `github.com`, exactly two path parts, no query and no fragment. Any other value is refused with the form that is wanted, at `doc_link.repository` for the model's value and at `doc_link` for the pubspec's.

`doc_link: needs doc` and `doc_link: needs claims` when the model lacks either. The tool reads `pubspec.yaml` when it reads the model; a pubspec with no `version:`, or no repository from either place, stops it with exit 2 and a message that starts with `doc_link:`.

```yaml
doc_link: { repository: "https://github.com/whuppi/example" }
```

### probe

| Property | Value |
|---|---|
| Type | text, a path |
| Default | none: no probe file |
| Meaning | The generated Dart file that asks a browser about each outside call. Section 7 describes it. |
| Wrong value | An empty text: `probe: is empty`. Without `seams` and `extra_calls`: `probe: needs seams or needs`. |

### row_keys

| Property | Value |
|---|---|
| Type | text, a path |
| Default | none |
| Meaning | A file of the row keys the CI row actions know: one key per line, blank lines and lines that start with `#` skipped. Every row key on a check or on a value must be in it. The path is read from whuppi/ci's own tree, the one this tool sits in, never from the package: a package has no copy of it. |
| Wrong value | An empty text: `row_keys: is empty`. A missing file stops the tool with exit 2: `row_keys: <path> does not exist`. A key not in the file raises `unknown-key`. |

### ranges

A map from a range name to where its numbers come from. A range holds the supported versions of one platform, such as Android or Chrome. It has one of three forms:

- **flutter**: the phrase comes from a card of Flutter's supported-platforms file. Keys: `flutter`, `tracks`, `releases`.
- **stated**: a phrase you write yourself, for a target Flutter does not list. Keys: `stated`, `arch`, `source`, `tracks`, `releases`, and with `engine_of`: `engine`, `engine_version`.
- **computed**: no phrase at all. The floor is what the package's own calls need, and the table says it with the year of that release. Keys: `tracks`, `arch`, `floor`, `why`, `engine_of`, `needs_features`.

A map with `flutter` is the first form; else a map with `stated` or `source` is the second; every other map is the third. A key outside the form in use is `is not a known key`.

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `flutter` | text | flutter form | The name of a card in Flutter's supported-platforms file. |
| `stated` | safe text | stated form, with `arch` and `source` | A phrase you state yourself, such as `15, 26, 27`. No templates. |
| `arch` | safe text | stated form; optional in the computed form (default empty) | The architectures that go with the phrase. No templates. |
| `source` | text | stated form | The address the phrase comes from. The tool checks that the key is there and never reads it. |
| `tracks` | text | computed form; optional in the others | `bcd/<browser id>` or `native/<system id>`: the id whose compat data the range's calls are checked against. Another shape: `"x" is not bcd/<browser id> or native/<system id>`. |
| `releases` | text | no; flutter and stated form | The system whose releases name the range's versions in the support table (`android`, `ios`, `macos`, `windows`, `linux`), for a range with no `tracks: native/<system id>`, which names it already. A range with neither prints the maker's own words. |
| `needs_features` | list of compat keys | no, computed form on `tracks: bcd/...` | Compat keys (such as `webassembly.garbage-collection`) that the range's browser must have for its calls to run. Each raises the range's floor to its first version in that browser's compat data, and no other range's: the floor is the greatest of what the calls need, these features and the model's `floor`. The model adds no cell from them: a version below the floor is outside the range's claim, which the document states as "<floor> and newer". The lock holds each feature's first version as `features`. Errors: `needs a non-empty list of compat keys`, `"x" is not a compat key`, `is listed twice`, `only a range that tracks bcd/... has features in the compat data`. |
| `floor` | dotted number | no, computed form only, with `why` | A floor above what the calls need, for a build the lowest runnable version cannot reach. A number such as `80` is read as text. Another shape: `"x" is not a dotted number`. |
| `why` | text | with `floor` | The reason for the `floor`. Not empty. `floor` without `why` is `ranges.x.why: is missing`; `why` without `floor` is `ranges.x.floor: is missing`. |
| `engine_of` | range name | no; computed or stated form | The browser of this range runs the engine of the named range's browser (section 6). A stated range cannot read its engine from the compat data, so it also takes `engine` (the engine's name, such as `WebKit`) and `engine_version` (its dotted version, the one its browser release ships), which its `source` must state for that release; the document prints both with the source. `engine` and `engine_version` without `engine_of`: `engine and engine_version need engine_of`; `engine_version` not a dotted number: `must be a dotted number`. The range must track `bcd/...`, and so must the named one, which must be another computed range with no `engine_of` itself. Errors, each at `ranges.x.engine_of`: `"y" is not a range`; `a range is not its own engine`; `"y" is not a computed range that tracks bcd/...`; `"y" has an engine_of itself; name the range it ends in`; `only a range that tracks bcd/... has an engine in the compat data`; `must be text`. On a flutter range it is `is not a known key`. A stated range with `engine_of` and no `engine` or `engine_version`: `ranges.x.engine: is missing`. |

A phrase such as `Latest 2` names no floor, so no form takes it (see section 6).

```yaml
ranges:
  android:    { flutter: Android, tracks: native/android }
  chrome:     { tracks: bcd/chrome, arch: "JavaScript, WebAssembly", floor: "115", why: "the oldest Chrome for Testing build" }
  firefox:    { tracks: bcd/firefox, arch: "JavaScript, WebAssembly" }
  dart-macos: { stated: "15, 26, 27", arch: "x64, Arm64", source: "https://dart.dev/get-dart#system-requirements" }
```

### claims

A list of the lines of the README's support table. Each entry is a map.

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `target` | safe text | yes | What the line is about, such as `Android`. No templates. |
| `range` | text | yes | A range name: `claims[0].range: there is no range "x"` for another. |

```yaml
claims:
  - { target: Android, range: android }
  - { target: "macOS, as a Dart tool", range: dart-macos }
```

### seams

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `web` | list of folders | no | The folders that may call the browser. |
| `native` | list of folders | no | The folders that may call the system. |

A folder is a text that is not blank and holds no control character: `seams.web[0]: must be a folder name`. The key `seams` has no default: without it the tool judges no outside call. A model with `seams` or `extra_calls` has a lock even when it has no `ranges`: `lock` writes the scanned calls and `check` compares them.

```yaml
seams:
  web:    [lib/src/web]
  native: [lib/src/os]
```

### source

| Property | Value |
|---|---|
| Type | list of folders |
| Default | `[lib]` |
| Meaning | The folders searched for imports of the outside world. A `.dart` file under them, outside every seam folder, that imports `dart:ffi`, `dart:js_interop`, `dart:js_interop_unsafe` or `package:web/...` raises `call-outside-seam`. |
| Wrong value | The same folder errors as `seams`. |

### names

A map. A browser name that the code reads as text, with `getProperty('locks'.toJS)`, has no type. Each entry says once what it is.

| Part | Type | Meaning and errors |
|---|---|---|
| key | text, not blank | The name the code reads: `names: has an empty name`. |
| value | `builtin`, `Interface` or `Interface.member` | `builtin` is a name of the language and has no data. The other two are the compat data entry `api.Interface` or `api.Interface.member`. Another shape: `names.x: "y" is not builtin, <Interface> or <Interface>.<member>`. |

```yaml
names:
  navigator: Navigator
  locks: Navigator.locks
```

### extra_calls

A list of calls the compiled program makes that no scan of the seam folders sees. Dart's compiler to JavaScript writes calls of its own, such as `Array.prototype.at` where an async function rethrows. A browser without them runs the program wrongly, so they count toward a range's floor. Each entry is a map; the list may be used with or without `seams`.

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `key` | text | yes | The path of the call in the compat data, such as `javascript.builtins.Array.at`. An empty text: `extra_calls[0].key: is empty`. A path with an empty part: `has an empty part`. A path that starts with `api.`: `a browser API of the package's own code belongs in a seam folder, where the scan finds it`. A path listed twice: `is listed twice`. |
| `why` | text | yes | What makes the compiled program call it; not empty. It is the note of the call in the lock and in the document. |

```yaml
extra_calls:
  - key: javascript.builtins.Array.at
    why: "dart2js calls it where an async function rethrows; Chrome has it from 92"
```

### exceptions

A list of statements that some calls may be newer than a floor, and why. Each entry is a map.

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `call` | text or list of text | yes | One or more patterns: `Interface`, `Interface.member` or `Interface.*`, each a data key without its `api.` start. `Interface.*` covers the interface and all its members. The call of a `extra_calls` entry is covered by its full key, such as `javascript.builtins.Array.at`, or by that key with a trailing `.*`. An empty list: `needs at least one pattern`. Another shape: `"x" is not a data key without its api. start (<Interface>, <Interface>.<member>) or the key of a need, with an optional trailing .*`. |
| `how` | text | yes | `detected` or `ignored`. Another word: `must be "detected" or "ignored", got "x"`. |
| `why` | text | yes | The reason; not empty (`why: is empty`). |
| `variant` | value | with `detected`, never with `ignored` | A value of some factor in some world that runs without the feature. It must be a value of a factor: `"x" is not a value of any factor`. With `ignored`: `an ignored call has none`. |

```yaml
exceptions:
  - call: ["LockManager.*", Navigator.locks]
    how: detected
    variant: no-web-locks
    why: "without Web Locks a commit rests on its transaction alone"
  - call: IDBRequest.result
    how: ignored
    why: "the result is read only after success"
```

### runners

Required. A map from a runner key, the value of `runs-on`, to the machine it stands for.

The standard title for each runner key the tool knows is in `tool/support_matrix/data/places.json`, under `labels`, so one machine says its name the same way in every model's row names: a key the file knows takes that title when the model gives none, and a title the model does give must equal it. A key the file does not know needs a `title` of its own. The action lint of this repository reads the file too.

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `title` | safe text | yes for a key outside the table, no for one inside it | The short name in row names, such as `ubuntu-x64`. No templates. A title for a key of the table that is not the table's is `runner-title`, and the message names the standard title. Two runners of one title are `duplicate-runner-title`, unless the table gives them both that title (the images of one machine class share it on purpose). |
| `at` | map from factor name to value | yes | The value this runner has for each factor that comes `from: runner`. |
| `versions` | map from range name to dotted number | no | The version of the system the runner has, in each range. A range name that does not exist: `runners.x.versions.y: there is no range "y"`. |
| `ceiling` | whole number | no | The longest job in minutes this runner takes. Absent: the hosted runners' 360. A row whose timeout is over it is `timeout-over-ceiling`; a walk that is over it is split, or its values' limits are lowered. A self-hosted runner states its own limit here. |
| `slowdown` | whole number above 0 | no | How many times slower than a desk this machine may be. A row's `slowdown` is its runner's `slowdown` times the `slowdown` of each factor value on its cell that states one and the first matching `slowdowns` rule's factor, a missing one counting 1; a check with `inner_limit_seconds` gets it as `SLOWDOWN=<n>`. A runner with no `slowdown` cannot run a check with `inner_limit_seconds` (`no-slowdown`). Errors: `must be a whole number above 0`. |
| `scarce` | text | no | One line stating why the machines of this runner are scarce, with its source. A walk row (`walk_by`, below) is generated into the `rows-<class>-one-at-a-time` job of its class, which holds `strategy.max-parallel: 1`; the other rows of a scarce runner stay in their class's own block, and a `*` row over a table factor on a scarce runner must walk or state `each` (`scarce-unwalked`). Errors: `is empty; state the reason and its source`, `must be one line without a ", a \\ or a control character`. |

A row whose runner is newer than the newest number of a range it has a version in gets the row class `ahead`.

```yaml
runners:
  ubuntu-24.04:     { at: { where: linux, system: linux, cpu: x64, host: linux }, versions: { ubuntu: "24.04" } }
  self-hosted-mac:  { title: mac-lab, at: { where: macos, system: macos, cpu: arm64, host: macos }, versions: { dart-macos: "15" } }
```

### Virtual Macs

A runner key names the system a row claims. A **virtual Mac** of ci's may run a row of that label in its place: `tool/support_matrix/data/places.json` is the only home of the labels and of the machines, each with the labels it serves (`for`), the label it boots on (`host`), the row keys that boot it, its system, its minutes and `slowdown`, whether it needs the image key (`secret`), the row keys it cannot serve (`lacks`) and what a run there does not show (`not_shown`). A machine serves only a label of the same macOS major, Xcode major and processor, so the row claims the same in both places; a machine with no Xcode states an empty one. A model says nothing about any of this.

Whether a run uses the machines is the model's `virtual_macs` ("virtual_macs", below), which the plan table carries to every run, a pull request from a fork among them; only the manual run of whuppi/ci's own checks names another answer, with the input `virtual-macs`. Each row is one job, wherever it runs.

The tool gives a row the machine of its label unless the row or its check states `no_virtual_mac` or the row's keys name something the machine `lacks` (a key counts when its value is neither empty nor `false`). In a model whose `virtual_macs` is `true` a macOS row that no machine runs is the problem `no-virtual-mac` unless it states why with its `roadmap` line. Such a row carries both answers, chosen by the run: the runner label asked for is `<label>><machine>`, which the plan answers with the machine's host label when the run uses the machine, and each value below is chosen by that answer. The field `virtual_mac` holds the machine's name or nothing, the limit in the machine is `boot_minutes` plus `slowdown` times the row's own limit, plus `login_minutes` when the row needs a login at a screen (the keys of the file's `login`), and a `SLOWDOWN` the check takes is multiplied by the machine's `slowdown`. A `virtual_mac_minutes` of the row, else of the check, replaces the computed limit. The `slowdown` 4 and `boot_minutes` 20 of the three arm64 machines cover the slowest hosted Linux processor met: a Safari suite needed 3.3 times its hosted limit on a Xeon 6973P-C, and the fetch and first boot took up to 16 minutes. The job's name ends in `[<machine>]` when it ran there. A walk runs one machine at a time on the hosted runner, and together where every row of its job has one machine and the run uses it.

Every row on a label of macOS has the field `label`: the system it claims, which the row's first step compares with the machine it finds. A row on such a label may not carry the keys that boot a machine (`machine-key`). A row of another label may, as whuppi/ci's own rows that prove each machine do; one that boots a machine needing the key is a job of its own, marked `needs_key` in the plan table, which a run without the key leaves out. A row that may run in a machine whose image needs the key has the field `needs_key`, true in the runs that put it there, and so has a row that boots such a machine itself: `.github/row-steps.yml` gives the key to exactly those rows, so a package's file names no machine. `check` and `write` say in a `support: note:` line how many rows need the hosted runner, and why.

### The strangers' workflow

Rows that need the image key cannot run in a pull request from a fork, which gets no secret. With `virtual_macs: true` the tool writes them a second time, into the workflow that carries the block `strangers-rows` (on `pull_request_target`, beside its blocks `runner-labels` and `gate-needs`) and the environment `strangers`. The tool writes their one step, at the ref the workflow calls `whuppi/ci/actions/plan` at; `strangers_source` (`folder`, `prepare`) says where a package's tree goes in the machine, when it is not the package folder itself. A row that a machine with an encrypted image would run is then marked `needs_key`, so a run without the key leaves its job out and no hosted Mac takes it. What the workflow may hold is the workflow lint's to say.

## Rows in a workflow of yours

A Mac job is a row the tool writes, in the checks and in any other workflow, so the switch decides everywhere. A check names the workflows of yours that run it: `also_in: [release.yml]` (its rows run in the checks and in those workflows) or `only_in: [sizes.yml]` (there alone, with no job in the checks). For each such check `write` fills one block, `rows-of-<check>`, in each named file, with the matrix lines of the check's rows: the fields of a row in the checks (the label pair, `label`, `virtual_mac`, both limits, `needs_key`). In a release workflow each line says `cache: off`, since a release builds from nothing. The lines go under `matrix: include:` of a job of that workflow; the triggers, the job, its steps, its uploads and its `needs` are yours. The workflow is named in `generated:` and carries the block and a `runner-labels` block, or `bad-rows-block` says what is missing.

The workflow has a `plan` job of its own, which runs the `plan` action on the model's plan table and so reads the switch: its `with:` holds the block `runner-labels` with the labels of the file's rows, and a job that holds a `rows-of` block `needs` it and takes `runs-on: ${{ matrix.runner }}`. A step of such a job passes `row: ${{ toJSON(matrix) }}` to `actions/row`, with the image key given as `image-key` by `needs_key` as in the checks. One job may hold the blocks of several checks, so its matrix has one line for each row of each. Since a release workflow runs each such target, a proof of an `artifact` of the check needs nothing more for `not-released`.

A value the factor's base choice takes passes no argument, so a make target of such a row defaults it (`ROW ?= linux`).

```yaml
jobs:
  plan:
    runs-on: ubuntu-24.04
    outputs:
      runners: ${{ steps.plan.outputs.runners }}
    steps:
      - uses: actions/checkout@v7
      - id: plan
        uses: whuppi/ci/actions/plan@vX.Y.Z
        with:
          event: ${{ github.event_name }}
          variables: ${{ toJSON(vars) }}
          holds-key: ${{ secrets.MACOS_VM_IMAGE_KEY != '' }}
          # support:begin runner-labels
          # support:end runner-labels
  compile:
    needs: [plan]
    strategy:
      matrix:
        include:
          # support:begin rows-of-compile-macos
          # support:end rows-of-compile-macos
    runs-on: ${{ matrix.runner }}
    timeout-minutes: ${{ matrix.job_timeout_minutes }}
    steps:
      - uses: actions/checkout@v7
      - uses: whuppi/ci/actions/row@vX.Y.Z
        with:
          row: ${{ toJSON(matrix) }}
          image-key: ${{ fromJSON(toJSON(matrix)).needs_key == true && secrets.MACOS_VM_IMAGE_KEY || '' }}
```

### virtual_macs

`true` or `false`, absent is `false`: the one switch of the virtual Macs, whether a run puts its Mac rows in them ("Virtual Macs", above). The tool writes `"virtual_macs": true` into the plan table for a model that says so, and the `plan` action reads it there, so a package's workflow gets no line. Errors: `virtual_macs: must be true or false`.

```yaml
virtual_macs: true
```

### unread

A list of gitignore patterns naming the files no row reads. Git decides what a pattern matches (`git check-ignore --no-index` and `git ls-files -c -i --exclude-from`), so the meaning is git's own: a pattern without a slash matches a name at any depth, `docs/` every file under a folder, a leading `!` keeps a file an earlier pattern removed. Each pattern is non-empty text with no control character (`unread[0]: must be a non-empty pattern`).

What the list does, in every row's copy of the repository, right after checkout: `actions/row-setup/drop_unread.sh` deletes every tracked file the list matches, before any step reads the tree. A row that starts reading one of them fails on its next run with "file not found", so a list that is wrong fails loudly, never silently. A folder the list names is empty to a row that loops over it. A check that verifies the content of those files runs in a static job, which is no row and always runs, or in a row that reads the whole tree (`unread: keep`).

A pull request whose every changed file is on the list takes the rows with `unread: keep` and no other: every other row deletes those files, so it cannot see the change. The `keep` rows of a class are therefore a job of their own (`rows-base-unread-keep`).

Two more rules, checked by `check`:

- A pattern may not match a tracked file under `.github/workflows/`, or a tracked file named `action.yml` or `action.yaml` anywhere: `"x" matches .github/workflows/ci.yml, which a row reads` (`unread-matches-workflow`). A row runs the workflows' jobs and the composite actions of the tree, so their files are never deleted. `check` runs `git ls-files -c -i --exclude-from` on each pattern alone.
- A pattern must match a tracked file: `"x" matches no tracked file` (`unread-matches-nothing`), so a stale pattern is found by `make support`.

`write` puts the list in `tool/unread.txt`, read by the deletion step, and in the `unread` block of the classes job, read by `plan`. `check` reports `stale-unread` when either differs from the model, or when the file exists with no `unread` key.

```yaml
unread: ['*.md', 'docs/', 'LICENSE']
```

A model that still has `paths` is refused: `paths: replaced by unread:, the files no row reads; remove paths and list them there`. A check with `paths` is refused the same way (`checks.x.paths: ...`).

### checks

Required. A map from a `make` target to what the make target is. A check is one of two shapes.

A local check has the key `local` and the keys that say what it proves (below), and no other (`checks.x.timeout_minutes: a local check has no key but local and what it proves`). `local` is a text that says why the check cannot run in CI, and is not empty. A local check has no row.

Every check, local or not, says what it proves, in one of two shapes: `kind` and `subject`, with `data` and `write` when it has them, or `proves`, a list of named proofs that each have their own.

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `kind` | word | yes, unless `proves` | What decides pass or fail, and so what a person does when it is red for a good reason. A new proof takes the first that answers yes: `budget` (a measured cost against a reference number), `strangers` (a pinned program or data set that takes no part in the build decides), `test` (the product's own code runs and assertions decide), `build` (the package's own toolchain accepts it), `sync` (two things of ours say the same, one side written by a writer), `lint` (a rule of ours read against files). A word outside the list: `"x" is not a kind (...)`. |
| `subject` | word | yes, unless `proves` | What is examined: `source` (tracked files as text), `product` (the built thing, running), `artifact` (a file that ships: the pub archive, a release asset, an APK), `doc` (a statement a reader relies on: a README, a changelog, a guide). A word outside the list: `"x" is not a subject (...)`. |
| `data` | list of paths | no | The tracked files or folders the proof reads. A path outside the repository: `"x" is not a path inside the repository`. A path git tracks nothing at is `untracked-data`; one a row of the check deletes is `unread-data`. |
| `write` | make target name | with `sync` and `budget` | The target that writes the side the proof compares with. `no-writer` without it; `unknown-writer` when `make -n` cannot run it. |
| `proves` | list | instead of `kind` and `subject` | Each entry is a map with `name` (a name, not listed twice), `kind`, `subject`, `data` and `write`. A check with `proves` and one of those four beside it: `a check has kind and subject or proves, not both`. |

A proof whose subject is `doc`, on a check with rows that does not set `keys: { unread: keep }`, is `doc-unread` when the model has an `unread` list, since every row deletes the files the list names. A proof whose subject is `artifact` on such a check is `artifact-unread`, since an archive holds those files too. It also needs a release workflow (`release.yml`, `self-release.yml` or another `release` file under `.github/workflows`), else it is `no-release-workflow`, and a job of one must run the check's make target, else it is `not-released`; the document names the workflows that run it. A job or step that is off (`if: false`) or allowed to fail, a dry run (`make -n`) and a `make` whose failure is swallowed (`|| true`) run nothing that counts, and a job that calls a workflow of this repository is followed into it. The tool reads a `make` word of a `run:`, the `make` of a step's `with:` or of the row it hands over, and fills `matrix.<key>` from the job's matrix.

A check that is not local also has these keys:

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `group` | safe text | yes | The word that starts the name of its rows, such as `pkg`. A group that is not lower-case letters, digits and hyphens is `bad-group`. |
| `title` | safe text | yes | The title in the names of its rows. An empty title, one padded with spaces, or one holding `(`, `)`, `[`, `]` or `": "` — the row-name formula's own characters — is `bad-title`. |
| `timeout_minutes` | whole number | yes, unless `local` | The CI timeout in minutes: the job's limit, which `actions/row-run` enforces on the make target and GitHub enforces on the job. A row takes it unless the row states its own. On a walking check it is the minutes outside the walk (checkout, setup, the summary); each walk row adds its values' limits (`walk_limits`). Absent: `checks.<name>.timeout_minutes: is missing`. Every row and check writes its `timeout_minutes:` into the generated blocks. |
| `inner_limit_seconds` | whole number of seconds above 0 | no | The longest single wait the target's own guards allow, in seconds at a desk. A row's timeout is its healthy timeout plus `ceil(inner_limit_seconds × slowdown / 60)` minutes, so one full expiry of the inner bound fits in the row's limit. Errors: `must be a whole number of seconds above 0`. |
| `hung` | make target name | no; only with `inner_limit_seconds` | The target that names what never finished. When a row's target is ended at its limit, `actions/row-run` runs this target once with the row's own limit reduced by `ROW_RUN_HUNG_LIMIT`, and the row's status stays the timeout. The row's generated entry carries `hung: <target>`. Errors: `only a check with inner_limit_seconds has one`. |
| `world` | text | no | The world whose cells the check's rows sit on: `checks.x.world: there is no world "y"`. Without it the check has no cells and no row. |
| `at` | map from factor name to value | no | The one value of a factor the check runs at. A cell of this check with another value cannot exist. Needs `world`: `checks.x.at: the check has no world`. Errors: `the world has no such factor`, `"v" is not a value of the factor`. |
| `keys` | map from row key to safe text | no | What a row of the check needs from its runner, such as `android-emulator: true`. No templates. |
| `not_in_check` | text | no | Why the check stays out of the Makefile's `check:` line and out of the `fast` block, such as `an hour of two processes; Checks runs it`. |
| `permissions` | map from GitHub scope to `read` or `write` | no | The GITHUB_TOKEN scopes the check's rows hold. Absent: the default `contents: read`. |
| `permissions_why` | text | yes, with `permissions` | Why the rows hold each scope; written as a comment on the job's `permissions:` line. Errors: `a check that states permissions says why it needs each one`, `only a check with permissions has one`. |
| `on_forks` | `true` or `false` | no; only with a `write` permission | The check's rows also run on a pull request from a fork. Without it a rows job with a write grant is dropped there. With it the job stays, GitHub lowers its token to read ([workflow syntax](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax): "if the workflow was triggered by a pull request event other than pull_request_target from a forked repository, and the Send write tokens to workflows from pull requests setting is not selected, the permissions are adjusted to change any write permissions to read only"). Rows with it are a job of their own, `rows-<class>-<grant>-on-forks`. Errors: `must be true or false`, `only a check with a write permission has one`. |
| `no_virtual_mac` | one line | no | Why the check's rows never run in a virtual Mac ("Virtual Macs", below). Every row of the check stays on the hosted runner. Errors: `is empty; say why the check's rows cannot run in a machine`, `must be one line without a control character`. A check that no machine would take anyway is `stale-no-virtual-mac`. |
| `hardware` | a map | no | What every row of the check asks of its processor ("Picking a runner by its hardware", above). |
| `also_in`, `only_in` | list of workflow file names | no | The workflows of yours that the check's rows are written into: beside the checks, or in their place ("Rows in a workflow of yours", above). A check has one of the two and a world. Errors: `names at least one workflow`, `is not a workflow's file name`, `names a workflow twice`, `a check has also_in or only_in, not both`, `the check has no world, so no rows to write into a workflow`. |
| `virtual_mac_minutes` | whole number above 0 | no | The limit in minutes of the check's rows in a machine, in place of the computed one. Errors: `must be a whole number of minutes above 0`. One that no row reads is `stale-virtual-mac-minutes`. |

```yaml
checks:
  lint-shell:  { group: static, title: Shell lint, kind: lint, subject: source, timeout_minutes: 10 }
  test-web:    { group: pkg, title: Web, world: web, kind: test, subject: product, timeout_minutes: 30 }
  test-guards:
    group: pkg
    title: Guards
    world: native
    timeout_minutes: 30
    proves:
      - { name: cancel-polls, kind: lint, subject: source, data: [tool/cancel_poll_allow.txt] }
      - { name: notices, kind: sync, subject: artifact, data: [NOTICES], write: notices }
  test-example-device: { local: "needs a phone the developer plugs in", kind: test, subject: product }
```

### worlds

Required. A map from a world name to a world.

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `view` | list of factor names | no | The factors whose value combinations title the rows of the grids in the document. It cannot name the factor `from: check`, a factor the world lacks, or a factor twice, and it cannot be empty. Default: the factors that come from the runner, in factor order. A world with none of them and no `view`, in a model with `doc`: `worlds.w.view: is missing, and the world has no factor that comes from the runner`. |
| `factors` | map from factor name to factor | yes | The axes of the world. At least one; exactly one of them has `from: check`: `needs exactly one factor with from: check, has N`. The order of the map is the order of the values in a cell id; the last factor varies fastest. |
| `never` | list | no | Regions that cannot exist. |
| `independent` | list | no | Pairs of factors that do not interact. |
| `artifacts` | a map | no | The files a package's build ships, one line each, read from a table: `{ file: <path>, value: <column>, at: { <factor>: <column> } }`. `file` is read from the folder the tool runs in and its `# columns:` line names the tab-separated columns; a cell's file is the `value` column of the line whose mapped columns equal the cell's values. A cell whose file no run cell loads is not covered by pairs, so it needs a row or a `todo`. A missing or malformed table is a `bad-table` problem. |
| `all_combinations` | list of lists of factor names | no | Sets of factors whose every occurring combination must be run. |
| `slowdowns` | list | no | Slowdown rules, in priority order: a map with `at` (a region) and `slowdown` (whole number above 0). The first rule whose region holds for a row's cell multiplies its factor into the row's slowdown. |
| `verdicts` | list | no | The rules, in priority order. |

A world that no check names is refused: `worlds.w: no check names this world`.

**A factor** is a map:

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `from` | `check` or `runner` | no | `check`: the values are the names of the checks that name this world, in the order of `checks`. `runner`: the value is a property of the runner. Without `from` the factor is a free choice of the row. Another word: `must be "check" or "runner", got "x"`. |
| `arg` | name | no | The `make` argument a free value is passed in, as `ARG=value`. A factor has `from` or `arg`, never both: `a factor has either from or arg`. Not blank. |
| `values` | list of names, or map from name to value info | required unless `from: check` or `values_from` | The choices. The first is the base choice. With `from: check` the key is refused: `a from: check factor takes its values from the checks`. With `values_from` the key is refused: `a factor has values or values_from, not both`. Errors: `needs at least one value`, `has a duplicate value`. |
| `values_from` | a table map | no | Read the values from a table file instead of listing them: `{ file: <path>, value: <column>, title: "<text with {column}>", class: <column>, keys: { <key>: "<text with {column}>" }, walk_by: <column>, walk_title: "<text with {column}>", each: "<why>", walk_why: "<why>", walk_limits: { file: <script>, each: [<VAR>, <VAR>] } }`. Only a factor the row chooses reads a table. `file` is the path of the table, read from the folder the tool runs in; its first machine-read line names the tab-separated columns: `# columns: <name> <name> …`. `value` is the column of value names, `title` the text for each value in row names with each `{column}` filled from the line, `class` the column of row classes and `keys` the row keys with the same `{column}` filling. The tool knows no file name and no column meaning: the model maps them, and every column and placeholder is checked against the table's header. A column named `runner` limits each line to the rows of that runner key. The first line of the table is the base choice, and every value names itself in row names without a `title_base`. Each bad table is a `bad-table` problem. |

**Walks.** A `*` row over a table factor on a plentiful runner is one row per line, as above. On a runner the model marks `scarce`, one row per value would draw one scarce machine per value, so the table may group its lines into walks:

| Key | Type | Meaning and errors |
|---|---|---|
| `walk_by` | column name | The column whose distinct values name the walks. A `*` row on a scarce runner then yields one row per walk, in the table's order: the row sits on every cell of its walk (`RunRow` holds the list of cells, and every cell of the walk gets the verdict `tested` with the row's name) and hands the walk's values to the check through the factor's own `arg`, comma-joined into one word (e.g. `RUNTIMES=15.2,15.4,15.5`). A walking factor must be the last of its world and have an `arg`: `a walking factor must be the last, the \`*\` cell walks it`, `is missing, a walk hands its values to the check through the factor's own arg`. |
| `walk_title` | text with `{<walk_by>}` | The row title of a walk, such as `"iOS runtimes {major}"`; required with `walk_by`. Every other `{…}` is refused: `must fill the walk column as "{<column>}"`. |
| `each` | one line | The written reason each value stays a row of its own even on a scarce runner; a `*` row over a walking factor and `each` cannot both stand: `a factor walks or lists each, not both`. |
| `walk_why` | one line | The written reason a walk forms on a runner the model does not mark `scarce`. Without it, walking there is `walk-not-scarce`. |

The table loader reads a walk column too: its lines must be adjacent (`walk-gap`), each line's walk value a name and not empty (`bad-table`). A `*` row over a table factor that neither walks nor states `each`, on a scarce runner, is `scarce-unwalked`.

**Walk limits.** A walking factor names the script that declares the limits its values run under, and the variables among them: `walk_limits: { file: <script>, each: [<VAR>, …] }`. The script declares each variable once, in its block of limit lines, `: "${NAME:=N}"   # reason`, one per line; the tool reads N from that line. A walk row's timeout is its check's `timeout_minutes` (the minutes outside the walk) plus `ceil(n × sum of the each-limits / 60)` minutes, n being the walk's number of values. A row that states its own `timeout_minutes` keeps it. A walk that names no limits, or a script that declares one of them not at all, is `walk-no-limits`, and its rows take the check's minutes alone. A check with `inner_limit_seconds` adds `ceil(inner_limit_seconds × slowdown / 60)` minutes to every one of its rows, the walk's included, and the sum is what `timeout-over-ceiling` compares.
| `range` | range name, or a map with `by` and `of` | no | The range `{floor}` and `{newest}` resolve in. Refused with `from: check`. |
| `listed` | map with `by` and `of` | no | The flutter card whose `arch` lists this factor's values, chosen by the value of `by`, as `range` is. A value of an upstream or argued cell that its card does not list is `by-unlisted`. Refused with `from: check`. Errors: `must be a map with by and of`; `"x" is not a range of a flutter: card`, at the `of` value; `"y" is not a value of "by"`; `the world has no other factor "by"`. |
| `bases` | list of value names | no | The values that are each a base choice of their own, for a factor the row chooses. It must hold the first value. Default: the first value alone. A row's class counts only the factors whose value is no base. Errors: `"x" is not a value of the factor`, `must hold the first value`, `has a duplicate value`, `only a factor the row chooses has bases`. For a `values_from` factor they are checked against the table's values, and each finding is `bad-table`. |
| `slowdown` (a factor value) | whole number above 0 | no | How many times slower than a desk this value makes a row, such as a browser inside a phone simulator. It multiplies into the row's `slowdown` (see `slowdown`, the runner's key). Errors: `must be a whole number above 0`. |
| `hardware` (a factor value) | a map | no | What a row on this value asks of its processor ("Picking a runner by its hardware", below). On a value of a factor from the runner, which is then found by the draw: no `prefer`, and no label's `at` states the value (`"x" is found by the draw; a label cannot promise it`). |
| `staged` | `true` or `false` | no | A stage: one row per value, in the listed order, each on a fresh machine. The row of a value waits for the row of the value before it, at the same other values, and runs only when that one succeeded. Its value reaches the check as `ARG=value` in every row, the first value included. Like a walk it must be the last factor, and it is the walk's twin: a row `world/*` stands for one row per value. Each stage is its own rows job (`rows-<class>[-<grant>]-stage-<value>`) and a `tested` cell. Errors: `must be the last, the \`*\` cell stages it`, `is missing, a stage hands each value to the check through the factor's own arg`, `only a factor the row chooses stages`, `a factor walks or stages, not both`, `a staged factor lists its values, it reads no table`. |
| `title_base` | `true` or `false` | no | Name the base value's title in row names too: the row on the base choice reads `Phone browser Safari on an iPhone` rather than `Phone browser`. The first value stays the base for the class computation. Only a factor the row chooses has a `title_base`. A `values_from` factor names its values without this key. |

A value info is a map with the optional keys `title` (safe text, the text for the value in row names, default the value's name), `keys` (a map from row key to safe text). Both can hold a template when the factor has a `range`. A range given as a map has two keys: `by`, another factor of the world, and `of`, a map from each value of that factor to a range name. `of` must name exactly the values of `by`: `must name exactly the values of "browser"`.

Two values of one factor with one title are `duplicate-value-title`, whether the title is the default name or a written one.

The `keys` of a value may be chosen by another factor, in the same shape: `keys: { by: browser, of: { chrome: { chrome: "{floor}" }, firefox: { firefox: "{floor}" } } }`. `by` is another factor of the world, not the value's own factor and not the `from: check` factor. `of` names exactly the values of `by`, with the same message as a range's, and each inner map is a plain map of row keys (it may be empty); a template in it follows the rule above. A map is read as chosen when it has exactly the keys `by` and `of` and `of` is a map; no key of a `row_keys` file is called `by` or `of`, so the two shapes cannot be mixed up. The `unknown-key` check reads the inner keys too.

```yaml
worlds:
  web:
    view: [browser, where]
    factors:
      check:   { from: check }
      browser:
        arg: BROWSER
        values:
          chrome:  { title: Chrome,  keys: { chrome: true } }
          firefox: { title: Firefox, keys: { firefox: true } }
      where:   { from: runner, values: [linux, macos, windows] }
      version:
        arg: BROWSER_VERSION
        range: { by: browser, of: { chrome: chrome, firefox: firefox } }
        values: [newest, floor]
  app:
    view: [host]
    factors:
      check: { from: check }
      host:  { from: runner, values: [linux, macos, windows] }
      api:
        range: android
        values:
          floor:  { title: "API {floor}",  keys: { api-level: "{floor}" } }
          newest: { title: "API {newest}", keys: { api-level: "{newest}" } }
```

A **region** is a map from factor name to a value or a list of values. A cell is in the region when, for every factor named, its value is one of those listed. Errors: `the world has no such factor`, `"v" is not a value of the factor`.

**`never`** is a list of maps with `at` (a region) and `why` (not empty). A cell in an `at` does not exist.

```yaml
never:
  - { at: { browser: safari, where: [linux, windows, android] }, why: "Safari exists on Apple's systems only" }
```

**`independent`** is a list of maps with `factors` (exactly two different factor names: `needs exactly two distinct factors`) and `why`. The tool leaves a pair named there out when it decides whether a cell is covered.

```yaml
independent:
  - { factors: [cpu, fs], why: "no filesystem code reads the CPU" }
```

**`all_combinations`** is a list of groups. Each group is a list of factor names, not empty. Every combination of the group's values that some cell has must also be in some run cell, or the tool raises `group-not-run`.

```yaml
all_combinations:
  - [check, system]
```

**`verdicts`** is a list of rules. The first rule whose region holds for a cell judges it.

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `at` | region | yes | The cells the rule judges. |
| `verdict` | text | yes | `argued`, `upstream`, `todo` or `untestable`. `tested` and `covered`: `"tested" is computed, not written`. Another word: `"x" is not a verdict`. Section 5 says what each means. |
| `why` | text | yes | The reason; not empty. |
| `rests_on` | region with one value per factor | no | Factor values to replace, to find the cell this verdict rests on. More or fewer than one value: `rests_on.f: needs exactly one value`. |
| `roadmap` | text, not empty | with `todo` | The item in the roadmap file that names the missing work. A `todo` without it: `a todo verdict needs one`. On any other verdict: `only a todo rule has a roadmap line`. |

```yaml
verdicts:
  - { at: { where: iphone, browser: [chrome, firefox] }, verdict: argued, rests_on: { browser: safari, where: macos }, why: "every iPhone browser is WebKit" }
  - { at: { where: [android, iphone] }, verdict: todo, why: "needs the harness that collects results over HTTP", roadmap: "Phone browsers" }
  - { at: { system: [android, ios] }, verdict: upstream, why: "run by the Flutter package's own rows" }
```

### rows

A list of the CI rows, in the order of the generated `rows` jobs. Each entry is a map.

| Key | Type | Required | Meaning and errors |
|---|---|---|---|
| `cell` | text | yes | The id of the cell the row sits on. It may end in `*` at a table factor: `android/check-android-emulator/linux/*` is one row per value of the table, each classed by the table's class column and skipped when the table's runner column names another runner; on a table with `walk_by` and a runner the model marks `scarce`, it is one row per walk instead, each sitting on every cell of the walk (section 4, "Walks"). |
| `runner` | text | yes | A key of `runners`. |
| `timeout_minutes` | whole number | no | The row's timeout in minutes. Absent: the check's, plus its `inner_limit_seconds` sum (see `inner_limit_seconds`). Not a number: `rows[0].timeout_minutes: must be a whole number`. |
| `hardware` | a map | no | What this row asks of its processor, joined with its check's and its values' ("Picking a runner by its hardware", above). |
| `virtual_mac_minutes` | whole number above 0 | no | The row's limit in minutes in a machine, in place of the check's and the computed one ("Virtual Macs"). |
| `no_virtual_mac` | one line | no | Why this row never runs in a virtual Mac, as a check's `no_virtual_mac` says it for all its rows. A row whose runner no machine stands for is `stale-no-virtual-mac`. A row line that names one value of a table takes that value out of the `*` row of the same runner, so one version of a walk can stay on the hosted runner. |
| `roadmap` | one line | yes, on a row or a check with `no_virtual_mac` in a model whose `virtual_macs` is `true` | The text in the roadmap that names the work that would move the row into a machine. A line the roadmap no longer holds is `no-virtual-mac-roadmap`. With the switch on, a macOS row that no machine runs and that states no reason with its roadmap line is `no-virtual-mac`. |

A row entry takes no `class` key: a row is classed by what it proves. A typed class is a table factor's class column, with a `why` column beside it, and it only makes a row commoner than the class it computes to (`bad-row-class`). The model refuses `class` on a row: `rows[0].class: a row entry takes no class; ...`.

```yaml
rows:
  - { cell: web/test-web/chrome/linux/newest/normal/js, runner: ubuntu-24.04, timeout_minutes: 30 }
  - { cell: native/test-unit/linux/x64/default/pinned,  runner: ubuntu-24.04 }
```

The tool derives the rest of a row from its cell:

- **Name**: `<group>: <title> (<runner title>)<mark>`. The title is the check's title, then the title of each free factor whose value is not the base choice, so `Web` is the base row and `Web Firefox, floor` has two changes. A factor with `title_base` names its base value too, and a table factor always names its values. A walk row's title is its `walk_title` with the walk filled in, with no check title, so `capability: iOS runtimes 18 (macos-arm64) [pairwise]`. The mark is empty, ` [portability]`, ` [pairwise]` or ` [ahead]`.
- **Class**: `ahead` when the runner's `versions` are newer than the range's newest number. Otherwise `portability` when a row on an earlier runner of `runners` has the same check and the same free values, on another runner. The base is the row on the first runner of `runners` that has them, so the order of `rows` never changes a class. Otherwise `base` when at most one free factor is off its base choice, and `pairwise` when more are. A value that the factor's `bases` names is not off base: with `bases: [chrome, firefox]` the floor of Firefox is one step from a base, as the floor of Chrome is. An `ahead` row never takes the place of the base row. A row on a cell that an argued rule with `rests_on` judges is `sample`: it tests what the argument assumes. A table factor's class column may make a line's row commoner than the computed class, never rarer (`bad-row-class`), and the `why` column says why.
- **Arguments**: `ARG=value` for each free factor that has an `arg` and is off its base choice.
- **Row keys**: those of the check, then those of each value of the cell, with templates filled in; the keys stay in the order they first appear. When the check and the values give one key more than one text, equal texts are one, and `true` together with one other text gives that text (the value names a specific build of what `true` asks for). Two different texts, neither of them `true`, and `false` with anything else, raise `key-conflict`.

## Picking a runner by its hardware

GitHub's runners of one label are not one machine: `ubuntu-24.04` is seven kinds of processor, and a row lands on whichever is free. `hardware` says what yours must be, or what you would rather have. It goes on a check, on a value of a factor, or on a row, and a row's ask is all of them together.

```yaml
hardware: { prefer: { speed: fast } }              # a fast one if it comes; never red for it
hardware: { speed: fast }                          # a fast one, or red
hardware: { maker: intel, prefer: { speed: fast } } # Intel for sure, rather fast
hardware: { maker: amd, speed: slow }              # AMD and slow
hardware: { has: [avx512f] }                       # an instruction set
hardware: { has: [avx2], lacks: [avx512f] }        # the AVX2 path
hardware: { model: "EPYC 7763" }                   # one model
```

- **A must** is everything outside `prefer`. The first step of the row holds the processor against it, before anything is fetched. Where the runner is one of many kinds, the row is drawn: up to 6 draws, and the last red, naming what each found. Elsewhere it is judged once. Run the job again for another draw.
- **A wish** is everything inside `prefer`. A drawn row with only a wish gets 2 draws, the second taking what came; it never makes a row red.
- **`and`** is every trait written; **`or`** is a list inside one trait: `maker: [intel, amd]` or `model: ["8370C", "8573C"]` is one of them, and `has: [avx2, bmi2]` is all of them.
- **`speed`** is a fact of a processor and the place the row runs in. ci measured the arm64 virtual Macs and x86Sim; elsewhere a must on `speed` is `hardware-unmeasured`. `fast` is under 1.5 times the fastest processor measured there, `slow` is 1.5 or more, and a processor ci did not measure there is neither.
- **A value that comes from the runner** may carry `hardware`, which makes it found: no label states it, a row's cell names it, and the first step judges it. One value of that factor may carry none, which is "whatever comes". Write it so where a green row on other hardware would make the document say something untrue, as "the limits hold on a slow processor".
- **A drawn row** is a chain of jobs in the generated workflow, one a draw, named `<row> [draw k of N]`: a draw that gives its runner back ends green in seconds, the rest are skipped, and the gate is green only when exactly one draw ran the row. A drawn row needs the step of the `row_steps` file that runs `actions/row` to have `id: row` (`row-steps`), since the gate reads from its outputs whether a draw gave its runner back. The steps after that one run on a draw that gave its runner back too, where nothing of the row ran and `test-results/` is empty: an upload there finds nothing and passes, and a step that needs the results needs `if: steps.row.outputs.gave-back != 'true'`, or it turns the draw red. A release, a job of your own workflow and the strangers' road judge once and are never drawn, and so does a walk.
- `support_matrix check` and `write` print, for each must on a drawn label, the share of GitHub's draws that meets it, and refuse one under 10 %.

The words `has` and `lacks` take are the kernel's flag words, and the levels `x86-64-v3` and `x86-64-v4`, of the processors ci has seen.

## 5. Verdicts and problems

### Verdicts

Every cell gets one verdict. The tool tries these in order and stops at the first that fits:

| Verdict | A cell gets it when |
|---|---|
| `tested` | A row sits on the cell. |
| `covered` | No row sits on it, but every counted pair of its values is shown together by some tested cell. A pair of factors counts unless an `independent` entry names it. |
| `argued` | A rule with `verdict: argued` is the first whose region holds. Not run; the rule's `why` is the reason. |
| `upstream` | A rule with `verdict: upstream` is the first that holds. The layer below the package promises it. |
| `todo` | A rule with `verdict: todo` is the first that holds. A gap to close; the rule's `roadmap` names it in the roadmap file. |
| `untestable` | A rule with `verdict: untestable` is the first that holds. The cell cannot be tested. |

A cell that no row, no pair and no rule judges has no verdict, which is the problem `no-verdict`. A cell that a `never` entry removes is not a cell, so it has no verdict and no problem. A rule that is not the first to hold for any cell is `stale-rule`.

The summary line counts verdicts with these names: `tested 7, covered 1, argued 24, todo 110, no verdict 2`.

### Problems

Every problem name the tool can report. A row whose second column starts with `lock:` is raised by the command `lock` only; `check` raises all the others. `rows`, `block`, `write` and `cell` stop on the lock problems (`missing-lock`, `bad-lock`, `stale-lock`) and on the problems of deriving rows and blocks. `bad-table` comes before every command: a model whose table cannot be read derives nothing.

| Name | Raised when | Usual fix | Source |
|---|---|---|---|
| `bad-lock` | The lock file cannot be read, or is not a lock: the text is not JSON, or lacks a part of the lock. | Run `lock`. | `support_matrix.dart` |
| `bad-rows-block` | Rows have no block to be written into: the model has rows and no generated file carries `rows`; a check names a workflow in `also_in` or `only_in` that `generated:` does not hold or that carries no `rows-of-<check>`; a file carries such a block for a check that does not name it, or carries one and no `runner-labels` block. | Add the marker lines, or name the file. | `support_matrix.dart` |
| `bad-gate-block` | `check`: no generated file carries the `gate-needs` block. | Add the `gate-needs` marker lines inside the gate job, then run `write`. | `support_matrix.dart` |
| `row-steps` | The model's `row_steps` file does not exist, or an expression of it reads `matrix`. | Name a file of steps that exists, and read the row from `env.CI_ROW`. | `support_matrix.dart` |
| `stale-plan` | `tool/support.plan.json` does not exist or differs from what the model yields. | Run `write`. | `support_matrix.dart` |
| `bad-phrase` | `lock`: the phrase of a range names no number. | Fix the card's `supported` text or the range's `stated`. | `src/lock.dart` |
| `bad-group` | A check's `group` is not lower-case letters, digits and hyphens, which the shared CI's workflow lint sorts job names by. | Write the group in that shape. | `src/names.dart` |
| `bad-title` | A check, value or runner title is empty, starts or ends with a space, or holds `(`, `)`, `[`, `]` or `": "`: the row-name formula's own characters. | Rewrite the title without them. | `src/names.dart` |
| `bad-row-class` | A row states a `class` that places it in a commoner run than the one it computes to, or names that class again; or a table's class column says the same for its line. | State a rarer class, take the key out, or fix the table line. | `src/rows.dart` |
| `doc-unread` | A proof of a doc is on a check whose rows delete the unread files. | Give the check `keys: { unread: keep }`. | `src/proofs.dart` |
| `artifact-unread` | A proof of an artifact is on a check whose rows delete the unread files, which the archive holds. | Give the check `keys: { unread: keep }`. | `src/proofs.dart` |
| `no-kind` | A proof states no `kind` or no `subject`. | State both, or name the proofs in `proves`. | `src/proofs.dart` |
| `no-release-workflow` | A proof of an artifact, and no release workflow under `.github/workflows`. | Add the workflow, or give the proof the subject it has. | `src/proofs.dart` |
| `not-released` | A proof of an artifact, and no job of a release workflow runs `make` of its check. | Run the target in a release job, or give the proof the subject it has. | `src/proofs.dart` |
| `no-writer` | A `sync` or `budget` proof names no `write`. | Name the make target that writes its side. | `src/proofs.dart` |
| `unknown-writer` | `make -n` cannot run the target of `write`. | Add the target, or fix its name. | `src/proofs.dart` |
| `unread-data` | A `data` file is one the check's rows delete (`unread`). | Keep it off the `unread` list, or give the check `keys: { unread: keep }`. | `src/proofs.dart` |
| `untracked-data` | git tracks nothing at a `data` path. | Commit the file, or fix the path. | `src/proofs.dart` |
| `bad-table` | A `values_from` table has no `# columns:` line, holds no line of values or no column the model maps, gives a line another number of fields, names a value twice, names a value that is not a name, gives a class word outside the four, gives a walk-column value that is empty or not a name, or fills a title or row key text that is not safe text. | Fix the table file or the mapping. | `src/tables.dart` |
| `rests-on-missing` | A rule's `rests_on` points at a cell that does not exist. | Fix the `rests_on` region. | `src/verdict.dart` |
| `rests-on-unjudged` | The cell a rule rests on has no verdict, or rests on another cell itself. | Judge that cell, or point `rests_on` at a run cell. | `src/verdict.dart` |
| `argued-no-rests-on` | A rule with `verdict: argued` names no `rests_on`, so it rests on no cell the tool can look at. | Name the run cell it rests on in `rests_on`, or make the rule `todo` or a row. | `src/verdict.dart` |
| `rests-on-leaves-pairs` | An unseen value pair of an argued cell involves neither factor its `rests_on` swaps, so the cell's `rests_on` says nothing about it. | Add a run cell that shows the pair, or swap one of its factors in `rests_on`. | `src/verdict.dart` |
| `rests-on-other-artifact` | An argued cell and its `rests_on` cell ship different files, so one run cannot vouch for the other. | Name a `rests_on` cell that ships the same file, or make the rule `todo`. | `src/verdict.dart` |
| `by-unlisted` | An upstream or argued cell has a value of a factor with `listed` that the card of its value does not list in its `arch`. | Make the rule `todo`, or give the factor the card that lists the value. | `src/verdict.dart` |
| `exception-unrun` | A detected exception names a variant that no run row's cell has. | Run a row on the variant, or remove the exception. | `src/calls.dart` |
| `call-above-floor` | A scanned call has its first version after the floor of a flutter or stated range that tracks it, or has none (`never`), also in a computed range. | Raise the floor, remove the call, or add an exception. | `src/calls.dart` |
| `call-outside-seam` | A file under `source` and outside every seam folder imports `dart:ffi`, `dart:js_interop`, `dart:js_interop_unsafe` or `package:web`. | Move the call into a seam folder. | `src/calls.dart` |
| `key-conflict` | Two values of a cell, or the check and a value, give one row key two texts. | Rename a key or change a value. | `src/rows.dart` |
| `check-not-run` | A check with a world, not local, has no row. | Add a row, or make the check `local`. | `src/rows.dart` |
| `duplicate-row` | One cell and runner are listed twice. | Delete one entry. | `src/rows.dart` |
| `duplicate-row-name` | Two rows would have one name. | Change a title so the names differ. | `src/rows.dart` |
| `duplicate-runner-title` | Two runners of the model carry one title that the tool's runner table does not give to both of their keys. | Give one of them its own title, or take both labels out. | `src/runner_labels.dart` |
| `duplicate-value-title` | Two values of one factor title the same text, a written title or another value's name. | Change a title. | `src/names.dart` |
| `engine-below-rows` | A range with `engine_of` has, at its floor, an older version of the engine than the named range's browser has at its floor, the oldest a row runs. | Raise the range's floor, or name another range. | `src/calls.dart` |
| `engine-differs` | A range with `engine_of` has, at its floor, another engine than the named range's browser has at its floor. | Raise the floor to a release of that engine, or drop `engine_of`. | `src/calls.dart` |
| `engine-unknown` | The compat data has no release of a browser at the floor of a range with `engine_of`, or of the named range. | Fix the floor, or run `lock` against newer data. | `src/calls.dart` |
| `group-not-run` | A combination of an `all_combinations` group occurs in a cell and in no run cell. | Add a row for it. | `src/coverage.dart` |
| `long-name` | A row name runs over 100 characters. | Shorten a title, or fold two factors into one. | `src/names.dart` |
| `missing-block` | A file in `generated` does not exist or has no `support:begin` line. | Create the file and its marker lines. | `src/files.dart` |
| `missing-lock` | The model has ranges, seams or calls and names no lock (no `lock:` key), or the lock file it names does not exist. | Add `lock:` to `tool/support.yaml`, then run `lock`. | `support_matrix.dart` |
| `no-base-cell` | A check's base cell does not exist, or the first runner has no value for a runner factor of the world. | Change the first runner, or the `never` entry. | `src/generate.dart` |
| `no-floor` | A computed range has no floor: no call of the seams has a version for its id, and the model gives no `floor`. | State the range, or add a `floor` with its `why`. | `src/calls.dart` |
| `no-data` | `lock`: the compat data has no entry for a call. | Check the key in the message against the compat data. | `src/calls.dart` |
| `no-number` | A template needs a number that the range lacks, such as `{newest}` for a computed range, which has no newest. The message is `<where>: the range "<name>" has no <floor\|newest> number`. | Use a range with the number, or drop the template. | `src/rows.dart`, `src/generate.dart`, `support_matrix.dart` |
| `no-such-cell` | A row names an id that is no combination, or a cell a `never` entry removes. | Fix the id; the message says why. | `src/rows.dart` |
| `no-verdict` | A cell has no verdict. | Add a row, or a rule. `suggest` lists rows. | `src/verdict.dart` |
| `partial-support` | A call's data says a tracked browser has it only in part, and no exception covers the call. | Add an exception, or remove the call. | `src/calls.dart` |
| `walk-gap` | A walk's lines in a `values_from` table are not adjacent: the lines carrying one value of the walk column are split by lines of another walk. A row runs its walk in the table's order, so a split walk means the machine comes back to it after moving on. | Move the lines together in the table file. | `src/tables.dart` |
| `workflow-size` | A generated workflow is over 400 KB, which nears GitHub's limit of 500 KB. | Draw fewer rows. | `bin/support_matrix.dart` |
| `hardware-conflict` | Two of the check, a value and the row give one trait two values. | Give the trait one value. | `src/rows.dart` |
| `hardware-rare` | Under 10 % of the counted draws meet the musts. | Ask for less, or take the row's claim off. | `src/hardware.dart` |
| `hardware-not-drawn` | A must on a label whose processors are of another kind than any the table counted, such as a maker on an arm64 label. | Put the row on a drawn label, or take the must off. | `src/hardware.dart` |
| `hardware-unmeasured` | A must on `speed` where ci measured none. | Ask in a place ci measured, or ask by `model`. | `src/hardware.dart` |
| `hardware-short` | A wish on a row whose limit is under 30 minutes. | Take the wish off a short row. | `src/hardware.dart` |
| `hardware-walk` | A walk that asks for hardware on a drawn label. | Take the ask off the walk. | `src/hardware.dart` |
| `walk-base` | A row of a walk computes to the class `base`. A walk is never base, since its ends are rows of their own. | Type the lines of the walk a class other than `base` in the table's class column, with its `why`. | `src/rows.dart` |
| `walk-not-scarce` | A `*` row over a walking table runs on a runner the model does not mark `scarce`, without a `walk_why`. Walking answers a machine shortage; state the reason it stands here, or let the values take rows of their own. | Add `walk_why` with the reason, or take `walk_by` out. | `src/rows.dart` |
| `machine-key` | A row on a label that has a machine carries a key that boots one. | Take the key off; the run writes it. | `src/rows.dart` |
| `bad-strangers-block` | Rows need the image key and no generated workflow carries the block `strangers-rows`, or one that does lacks its `runner-labels` or `gate-needs` block, or that workflow calls no `whuppi/ci/actions/plan`. | Add the marker lines and the key. | `bin/support_matrix.dart` |

| `stale-no-virtual-mac` | A check states `no_virtual_mac` and none of its rows would run in a machine anyway, or a row states it and no machine stands for its runner. | Take the key off. | `src/rows.dart` |
| `no-virtual-mac` | `virtual_macs` is `true` and a macOS row that no virtual Mac runs states no `no_virtual_mac` with its `roadmap` line. | Give it a place a machine serves, or state both. | `src/rows.dart` |
| `no-virtual-mac-roadmap` | A `roadmap` line of a `no_virtual_mac` is not in the roadmap. | Restore the line, or take the exception off. | `src/rows.dart` |
| `stale-virtual-mac-minutes` | A check or a row states `virtual_mac_minutes` that no row in a machine reads. | Take the key off. | `src/rows.dart` |
| `virtual-mac-system` | The tool's own places file, judged by its test: a machine serves a label of another macOS major, Xcode major or processor, or for an unknown label. | Fix `places.json`. | `src/places.dart` |
| `virtual-mac-host` | The same file: a machine's host is a label it serves, is no label or has a machine itself, or one of its keys is not in `row_keys.txt`. | Fix `places.json`. | `src/places.dart` |
| `virtual-mac-twice` | The same file: two machines serve one label. | Fix `places.json`. | `src/places.dart` |
| `runner-title` | A runner key the tool's runner table knows carries a title that is not the table's. | Use the title the message names, or take the `title` out. | `src/runner_labels.dart` |
| `runner-mismatch` | A row's runner has another value for a runner factor than its cell. | Use the right runner, or fix the cell. | `src/rows.dart` |
| `scarce-unwalked` | A `*` row over a table factor runs on a runner the model marks `scarce`, and the table says neither `walks` nor `each`: one row per value would draw a scarce machine per value. | Walk the table, state `each` with the reason, or move the row to a plentiful runner. | `src/rows.dart` |
| `stage-mixed-class` | The stages of one cell group (the same values in every other factor) are in more than one class. A stage's row takes the class of its own cell, so one group with two classes has no single job to wait in. | State every stage in the factor's `bases`, or give the stages rows of their own. | `src/rows.dart` |
| `walk-no-limits` | A walking factor names no `walk_limits`, or its script declares one of the named variables in no block line. The walk's rows take their check's minutes alone, so a walk that runs its values longer than that is not bounded. | Name the script and the variables in `walk_limits`, and declare each in the script's block of limit lines. | `src/tables.dart` |
| `timeout-over-ceiling` | A row's timeout is over its runner's `ceiling` (360 for a runner that states none), or its limit in a machine is over the hosted 360: the job would be cancelled by the platform before its own limit. The message names the row and its minutes. | Split the walk, lower the values' limits, or state a `ceiling` the runner has. | `src/rows.dart` |
| `no-slowdown` | A check states `inner_limit_seconds` and its row's runner states no `slowdown`. The row still runs, at a slowdown of 1, so its bound is not scaled for the machine. | State `slowdown` on the runner. | `src/rows.dart` |
| `stale-block` | A block in a generated file differs from what the model yields. | Run `write`. | `support_matrix.dart` |
| `stale-doc` | The document does not exist or differs. | Run `write`. | `support_matrix.dart` |
| `stale-floor` | The `floor` of a computed range is not above what the calls already need. | Delete the `floor` and its `why`. | `src/calls.dart` |
| `stale-exception` | No scanned call matches an exception. | Delete the exception, or fix its pattern. | `src/calls.dart` |
| `stale-lock` | The lock's ranges differ from what the model and the lock's cards yield, the scanned calls and the model's needs differ from the lock's (a need added, removed or given another `why` is stale), a native call counts for other systems than the lock has it for (a file that no `seams.runs_on` entry names is named), a claim names a range the lock lacks, or the lock has no release date for a claimed browser's floor. | Run `lock`. | `support_matrix.dart`, `src/generate.dart` |
| `stale-probe` | The probe file does not exist or differs, or the model has no lock to take calls from, or a call cannot be written into it. | Run `write`. | `support_matrix.dart` |
| `stale-rule` | A rule is the first to hold for no cell. | Delete or fix the rule. | `src/verdict.dart` |
| `stale-symbol` | A row of the native symbol table is used by no scanned native call. | Delete the row. | `src/calls.dart` |
| `narrow-file-reached` | A file that `seams.runs_on` narrows is re-exported by a file that runs on more systems than it does (a file may import it, never re-export it), or is reached by one with no strict platform guard (`Platform.isX`, or several joined by `\|\|`) that lies inside its set. Names both files. | Move the use under a guard of its systems, or narrow the reaching file. | `src/calls.dart` |
| `stale-system-value` | A typed row value for a system that no file making the call runs on. | Delete the value. | `src/calls.dart` |
| `stale-seam-entry` | A `seams.runs_on` pattern matches no file of the scan. | Fix or delete the entry. | `src/calls.dart` |
| `runs-on-overlap` | A file is named by two `seams.runs_on` entries. | Keep one. | `src/calls.dart` |
| `runs-on-unknown-system` | A `seams.runs_on` system is no tracked `native/<id>`. | Fix the id or track it. | `src/calls.dart` |
| `missing-system-value` | A native call's row has no value for a system the model tracks, and no exception covers the call. The scan does not know which system a call's file is built for, so the call counts for every tracked system; with no value it would count for none. | Give the row a value for the system, or except the call. | `src/calls.dart` |
| `todo-no-roadmap` | A `todo` rule's `roadmap` text is not in the roadmap file. | Add the item to the file, or fix the text. | `src/verdict.dart` |
| `unclosed-block` | A `support:begin` line has no matching `support:end` line. | Add the end line. | `src/files.dart` |
| `unknown-block` | A marker names a block the tool does not generate. | Use `rows`, `gate-needs`, `runner-labels`, `fast`, `make-check`, `unread` or `readme`. | `src/files.dart` |
| `stale-unread` | `check`: `tool/unread.txt` differs from the model's `unread` list, or exists when the model has none. | Run `write`. | `support_matrix.dart` |
| `unread-matches-nothing` | `check`: a pattern of `unread` matches no tracked file, by `git ls-files -c -i --exclude-from`. | Take the pattern out, or fix it. | `support_matrix.dart` |
| `unread-matches-workflow` | `check`: a pattern of `unread` matches a tracked file under `.github/workflows/`, or a tracked `action.yml` or `action.yaml`. | Take the pattern out; a row reads those files. | `support_matrix.dart` |
| `unknown-key` | A row key is not in the `row_keys` file. | Fix the key, or add it to the file. | `src/row_keys.dart` |
| `unknown-release` | A claim's oldest or newest version has no row in the tool's `data/system_releases.yaml`, or its `releases` names no system there. | Add the row in whuppi/ci from the maker's page, with its words. | `src/releases.dart` |
| `stale-arch-end` | `lock`: Flutter's file no longer holds the sentence of an `arch_ends` row. | Read the file again and correct the row in whuppi/ci. | `src/releases.dart` |
| `unknown-card` | `lock`: a range's `flutter` card is not in Flutter's file. | Fix the name. | `src/lock.dart` |
| `unknown-runner` | A row names a runner not in `runners`. | Fix the key. | `src/rows.dart` |
| `unknown-symbol` | `lock`: a native symbol is not in the symbol table. | Add the symbol to the table with its page and quote. | `src/calls.dart` |
| `unmapped-name` | `lock`: a `web name` call has no entry in `names`. | Add the name to `names`. | `src/calls.dart` |
| `unreadable-call` | `lock`: the scanner could not read the name of a call because it is not a string literal, or wrote a line the tool does not know. | Write the name as a string literal. | `src/calls.dart` |

## 6. Ranges and the lock

A range is a name for the supported versions of one platform. The lock keeps the numbers of every range, so `check` needs no network.

A range gets its phrase from one of two places: the `supported` attribute of a card in Flutter's file (`flutter`), or the model's own `stated`. A computed range has no phrase. The tool reads the phrase like this, after it replaces each `[words](address)` by `words`:

| Phrase | Floor | Newest |
|---|---|---|
| `X and newer` | X | none |
| `A to B` | A | B |
| `A, B, C` | the first part | the last part |

A number in a part is the first number in brackets, or else the first dotted number. So `Monterey (12) to Golden Gate (27)` gives 12 and 27. A part with no number is `bad-phrase`. So is `Latest N`, which names no floor: `"Latest 2": names no floor; give the range no card, only tracks, and its calls decide the floor`.

How a range gives a number:

- A range has one floor. For a flutter or stated range it is the lock's floor. For a computed range it is the greatest first version among its unexcepted calls (the minimum, section 7), raised to the model's `floor` when that is greater; it is none when there is neither, or no lock. The floor is never stored in the lock. Every reader takes it from there: the template `{floor}`, the `range:` line of `cell`, the README block, the document and the check of calls. `newest` is the lock's number only, and a computed range has none.
- A template `{floor}` or `{newest}` in a value title or row key becomes that number. When the range has no such number, the row or cell raises `no-number`. So a computed range has a `{floor}` and no `{newest}`.
- A value named `floor` or `newest`, in a factor with a range, prints a `range:` line in `cell` when the range has that number. The tool gives a value of any other name no number.
- `check` holds the calls to the floor. A computed range is said as `<floor> and newer` in the README line and the document, and the document's source cell says `the package's own calls`, with `; raised to <floor>: <why>` when the model's `floor` is the one that counts.

`lock` writes the lock file: `flutter` (the `ref` and every card), `ranges` (`phrase`, `arch`, `floor`, `newest`; a computed range has only an empty `phrase` and its `arch`, a range that tracks a browser has `released`, its floor to the day the compat data gives for it or empty text, and a range with `needs_features` also has `features`, each compat key to its first version), and, for a model with `seams`, `sources` (the version of the compat data) and `calls`. A call has its scanner line `call`, the compat data `key`, a `note`, `since` and `partial`. `since` maps each tracked id to the first version that has the call: a dotted number, `?` when the data says only that the call exists, or `never`. When a range has `engine_of`, `lock --bcd` also writes `engines`: for each browser a range with `engine_of` tracks, or that such a range names, every release version that has both facts, with its `engine` and `engine_version` from the compat data, keys sorted. A model with `engine_of` and a lock without `engines`, or with other browsers in it, is `stale-lock`.

`check` compares the lock with the model. A range the lock lacks, a number changed by hand, or a model change that yields other numbers is `stale-lock`. A lock file that cannot be read or parsed is `bad-lock`. `check` does not compare the lock's cards or `ref` with Flutter's file; only `lock` reads that file. `check` reads files. For a model with `seams` or `extra_calls` it compares the calls, and with `seams` it also starts the scanner, and the first time `dart compile kernel` for the scanner's snapshot. The tool never reaches the network.

### A browser that is another's engine

Edge, Opera and Samsung Internet run Chromium, as Chrome does. Such a browser has its own range with its own floor, computed from its own `since` column like any other, and it says `engine_of: <range>` to name the range whose engine it runs. The argument is proven from the lock's `engines`, never typed. At each range's floor the tool takes the release of its browser (the exact version, or the same number with a trailing `.0` added or removed) and holds:

- the release exists (`engine-unknown`);
- its engine is the engine of the named range's browser at that range's floor (`engine-differs`);
- its engine version is not below the named range's (`engine-below-rows`), so no row runs an engine older than the one the browser ships at its floor.

A range without a floor, or one whose named range has none, adds nothing: `no-floor` speaks. The document's Source cell of such a range reads `the package's own calls; <engine> <version> at its floor, the engine of <target>, whose rows run from <engine> <version>`, where the target is that of the claim of the named range, or its name when no claim states it; the README block is unchanged. The limit: the argument covers the engine only. What a vendor switches off or adds around it is not run.

## 7. Outside calls

A call outside the package is a call into the browser (`package:web`, `dart:js_interop_unsafe`) or into the system (`dart:ffi`). The model lists the folders that may make such calls as `seams`. The tool finds every call there, looks up the first version that has each one, and compares it with the floor of the range that tracks it.

### The scanner

`scan.dart FOLDER...` resolves every `.dart` file under the folders and prints one line per distinct call, sorted. It exits 0, or 2 with a message when a folder does not exist or a file does not resolve. `lock` and `check` run it on the seam folders. The lines:

| Line | A call that is |
|---|---|
| `web type X` | a `package:web` type used |
| `web construct X` | a constructor of such a type |
| `web argument X.name Via` | a named argument of such a constructor; `Via` is the web method the new object is passed to, or `-` |
| `web member X.m` | an instance member |
| `web static X.m` | a static member |
| `web setter X.m` | an assignment to a member |
| `web name TEXT` | a name read through `dart:js_interop_unsafe`; `?` when it is not a string literal |
| `native symbol NAME` | a symbol looked up through `dart:ffi`; `?` when it is not a string literal |

The scanner resolves your code through your package's own package configuration, so run `dart pub get` in your package first. A scan is cached; section 9 says where.

### Resolving a call

`lock` looks up each line in the compat data file, in the key `api.<Interface>.<member>`: a type is `api.X`, a constructor `api.X.X`, a static member `api.X.m_static`, a member the name as declared with one trailing `_` removed, and a setter whose name starts with `on` the event `api.X.<event>_event`, where `<event>` is the name without `on`. A type or a constructor that the data has no entry for is an options object with no data of its own. A member or a setter of such a type has none either: the data describes interfaces, and a plain object that a call takes or returns is not one, so the call carries the version. A `web argument` is the option parameter `api.Via.options_<name>_parameter` when the data has it, else the version of `Via` with a note; with `Via` `-` it has no data. A `web name` looks up the `names` entry. A `native symbol` looks up the symbol table, section 7 below.

For each tracked browser, the version of a call is `version_added` of the first statement without `flags`, `prefix` or `alternative_name`. A leading `≤` is removed, `true` becomes `?`, and `false` or no statement becomes `never`. A statement with `partial_implementation` makes the call partial for that browser.

### What the compiled program needs

The scanner sees the calls of your Dart code. The program that Dart compiles to JavaScript makes calls the scanner cannot see, and a browser without one runs it wrongly: in a Chromium that lacks `Array.prototype.at` (before 92), an async function that rethrows never completes. Each such call is a `extra_calls` entry with its compat data path and the reason. `lock` looks the path up at exactly that node, with the statement rules above, and writes one call per entry. Its line is `web need <key>`, its `key` is the path, and its `note` is the `why`. The call is a web call like the others: it sets the minimum of a computed range, can raise `call-above-floor` and `partial-support` for a stated range, and shows in the document's table of browser calls as `need <key>` with the `why` in the Note column. An exception covers it by its full key. A path the data lacks is `no-data`. The floor is still computed, never typed: the entry names the call, and the data gives the number.

With `probe`, a need whose key is `javascript.builtins.<Global>.<member>` gets the owner `<Global>.prototype` and the property `<member>`, a key `javascript.builtins.<Global>` gets an empty owner and the property `<Global>`, and any other key has no probe entry.

### The minimum

For a range with `tracks`, the minimum is the greatest first version among the calls of its kind (web for `bcd/...`, native for `native/...`), leaving out the calls an exception covers and the calls with `?`. It is `never` when a call is in no version. The minimum is the floor of a computed range; the model's `floor` raises it, and a `floor` that does not exceed the minimum is `stale-floor`. A computed range with no minimum and no `floor` is `no-floor`. No README column shows the minimum.

### Exceptions

A call newer than a floor is `call-above-floor`. An exception says why that is fine, and takes the call out of that check, out of `partial-support` and out of the minimum:

- `how: detected` with a `variant`: the code detects the missing feature and takes another path. The `variant` is a value of a factor that runs without the feature. The tool checks that the value exists; it does not check that a row runs it.
- `how: ignored`: the call is left out, and `why` says the reason.

An exception that no scanned call matches is `stale-exception`. The pattern `Interface.*` covers the interface and all its members.

### The symbol table

The native calls are looked up in a table of symbols, `native_symbols.yaml` beside the model, unless `lock --native` names another file. The package holds the rows for the symbols its own code looks up, and no other row. The table is the evidence for the systems ci cannot compute: a value needs a page and the quoted words of that page, and the page must be a commit id, a release tag or an SDK named by version, never a branch (`refs/heads/`, `/main/`, `/master/` are refused). Every entry has `since` and `source`:

```yaml
CFURLCreateFromFileSystemRepresentation:
  since: { ios: "15.0", macos: "12.0" }
  source:
    ios: { page: "iPhoneOS27.2.sdk: System/Library/Frameworks/CoreFoundation.framework/Headers/CFURL.h", quote: "CFURLRef CFURLCreateFromFileSystemRepresentation(...);" }
    macos: { page: "MacOSX27.2.sdk: System/Library/Frameworks/CoreFoundation.framework/Headers/CFURL.h", quote: "CFURLRef CFURLCreateFromFileSystemRepresentation(...);" }
```

- `since` maps each system id to a dotted number written as text: `ios`, `macos` and `windows` (the version number of the system, so Windows XP is `5.1`). `android` and `linux` are computed from the vendor's files (see the pins above) and a typed value for them is refused. A row may hold no typed value at all when the symbol is only computed, as `since: {}` with `source: {}`.
- A range tracks a system with `tracks: native/<id>`, and its numbers are of the same kind.
- `source` has one entry for each typed system in `since` and no other. Each entry has a non-empty `page` and a non-empty `quote`, and may have a `note`.
- Any other key is refused. The message starts with `symbols.<name>`.
- A native call with no row is `unknown-symbol`. A row that no scanned call uses is `stale-symbol`: delete it.

### The browser probe

With `probe` in the model, `write` makes a Dart file that asks a running browser whether each web call is there. It holds `supportProbes`, one entry per web call that has a data key (not the `web argument` calls, and no native call), and these functions: `ask` for one entry, `missingCalls()`, the calls this browser lacks that no exception covers, and `probeReport()`, one line for each call that is not plainly present. A web suite of the package calls `missingCalls()` and fails when the list is not empty. `make test-support-browser` runs the tool's own test of the probe in Chrome.

```dart
(
  call: 'web member IDBFactory.open',
  owner: 'IDBFactory.prototype',
  property: 'open',
  excepted: false,
),
```

## 8. Generated files

`write` fills these, and `check` fails when one differs. Every block is the text between a begin line and an end line. A marker line is alone on its line, in one of two forms: `# support:begin NAME` with `# support:end NAME`, and `<!-- support:begin NAME -->` with `<!-- support:end NAME -->`. The end line has the style of its begin line. The indent of the begin line is put before every generated line, and text outside the markers is never touched. A hand edit inside a block is `stale-block` in `check`; `write` replaces it.

| Block | Holds |
|---|---|
| `rows` | The whole rows jobs, one for each row class, grant, walk and stage the rows fall in and one more for those of its rows that keep the unread files, each with its `needs`, `if`, permissions, matrix, the `env` that holds the row and the steps of the `row_steps` file. A matrix line is `- { name: "...", runner: ..., make: ..., args: "...", <row keys>, timeout_minutes: N, class: <class> }`; `args` is left out when the row has none, a row of a macOS label has `label` after `runner`, and a row a machine may stand in for has `virtual_mac` there too, with its limits and a changed `args` as expressions of what the run uses. A file with rows and no `rows` block is `bad-rows-block`. |
| `strangers-rows` | The rows jobs of the strangers' workflow: those of `rows` whose rows need the image key and no grant that writes, each under the environment `strangers`. |
| `gate-needs` | The `needs:` line of the gate job: every other job of the workflow. A workflow with none is `bad-gate-block`. |
| `runner-labels` | The hosted runner labels the rows ask for, for a workflow that reads them; a row a machine may stand in for asks for `<label>><machine>`. |
| `fast` | One line for each check that is not local and has no `not_in_check`: `- { name: "...", make: ..., <row keys>, timeout_minutes: N }`. The row keys are those of the check's base cell, with the first runner for runner factors and the first value for the others; a check of the group `static` also says `unread: keep`. |
| `unread` | Only for a model with an `unread` list: `unread: |`, then each pattern indented two spaces, as the block scalar the classes action's `unread` input reads. |
| `make-check` | One line, `check:` and the names of the same checks as `fast`, in the order of `checks`. |
| `readme` | The support table, one line for each claim, only for a model with claims: `| Target | Architectures | Oldest | Newest |`. A system's cell is its name, number and year (`7.0, API 24 (2016)`, `Monterey 12 (2021)`), read from the tool's `data/system_releases.yaml`, and glibc's also names the distributions that carry it. A browser's oldest is its floor with the year of that release; its newest is the word `newest`, since the rows run the newest there is. A claim whose system stops running on one of its architectures gets a line for that architecture. A `\|` in a cell is escaped. With `doc_link`, a blank line and one more line follow the table: `Every cell, its verdict and its command: [docs/SUPPORT.md](<repository>/blob/v<version>/docs/SUPPORT.md)`, where `<version>` is the pubspec's `version:` as written (`release.sh` tags the changelog's version as `v<version>`) and the path is the `doc` path. A version bump without `write` is `stale-block`. A release changes the version in its tag's tree only, and `tool/ci/stamp_doc_link.sh` of the shared CI moves the link with it there. |

A marker for another name is `unknown-block`. A begin line with no end line is `unclosed-block`. A file in `generated` with no begin line, or that does not exist, is `missing-block`.

The files are named by the model's `generated` key. The model of the tool's fixture puts `rows` and `gate-needs` in `full-test.yml`, `fast` in `ci.yml`, `make-check` in `Makefile` and `readme` in `README.md`.

The plan table (`tool/support.plan.json`) lists the jobs of the `rows` block with their class, whether their rows keep the unread files (`"unread": "keep"` or `"drop"`), how many rows each runner label takes, grant and waits, `needs_key` on a job whose rows boot a machine that needs the image key, and `virtual_macs` at the top of the table when the model says `true`, all of which the `plan` action reads. A file that differs is `stale-plan`.

The **document** (`doc`) is a whole file written by the tool, with a banner comment on its first line. It holds, in order: the table of problem counts; for a model with claims and a lock, the table of supported versions (target, architectures, oldest, newest, source: the page of each named release, and a link named by the target to the address of a stated range, Flutter's file at the lock's `ref`, or `the package's own calls` for a computed range, with the engine argument when it has `engine_of`); for a model with seams and a lock, a table of browser calls and one of system calls; the table of proofs, claimed and not checked but for the writer, the data and the release job, each with its kind, subject, data, writer, check and rows, and, when a proof examines an artifact, the release workflows that run it; then, for a model with rows of a macOS label, "Where the Mac rows run": each such row with its label and its machine, or why it has none, and what a run in each named machine does not show; then, for each world, a summary, one grid for each check, the rows that run with the command that runs each, the rules with the number of cells each judged, the cells that cannot exist, and a folded list of every cell; at the end, a table of what each verdict word means. The grids have one row for each combination of the `view` factors and one column for the base choice and one for each other value of the remaining factors. A hand edit is `stale-doc`.

The **probe file** (`probe`) is a whole file too, and a hand edit is `stale-probe`.

## 9. Running it

This repository's own `Makefile` has the lines that run the tool's tests, in these two targets. They show the form a package can copy:

```make
DART ?= dart
export DART

test-tools:
	@if command -v $${DART%% *} >/dev/null 2>&1; then cd tool/support_matrix && $(DART) pub get && $(DART) analyze --fatal-infos . && $(DART) test; else echo "note: no Dart SDK ($$DART); CI runs the support gate's tests"; fi

test-support-browser:
	cd tool/support_matrix && $(DART) pub get && $(DART) test -p chrome test/probe_browser_test.dart
```

(`test-tools` in the real file has other lines too; only this one belongs to the support tool.) The one variable a developer may set is `DART`, the Dart command: `make test-tools DART=/path/to/dart`. A value with arguments works, because the guard tests only its first word. `test-support-browser` needs Chrome and is not part of `check`.

To run the check itself on a package, from the package root:

```text
bash tool/ci_tool.sh tool/support_matrix/support.sh check
```

The tool keeps two caches, and both are safe to delete:

- **The compiled scanner**, in the tool's own folder: `tool/support_matrix/.dart_tool/support_matrix/scan-<key>.dill`. The key is a hash of `scan.dart`, `tool/support_matrix/pubspec.lock` and the Dart version, so every package folder run shares one file. A new file deletes the old ones. When the compile fails, the scanner runs from source and the tool says so on standard error.
- **The scan**, in the folder where the tool runs: `.dart_tool/support_matrix/scan-<key>.txt`, one file. The key is a hash of the scanner, `.dart_tool/package_config.json` and every `.dart` file under the seam folders, so an edit of a seam file makes a new scan and deletes the old one. A failed scan writes nothing.

`--no-cache` reads neither cache, writes neither, and runs the scanner from source.

The tool needs no dev dependency in the package. Its dependencies (`analyzer`, `crypto` and `yaml`) are in `tool/support_matrix/pubspec.yaml`, and the package's own `pubspec.yaml` stays as it is.
