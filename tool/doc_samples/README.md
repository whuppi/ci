# The doc-samples tool

Holds every Dart sample in a package's Markdown documents equal to a region of a Dart file. The file is the home of the code, so the package's own formatter, analyzer and tests prove it. The fence on the page is a written copy: `check` refuses a page that differs, and `write` fills it again.

This document is for a person who writes a sample. How a package adopts the tool is in [`docs/UPDATING.md`](../../docs/UPDATING.md#adopting-the-doc-samples-tool).

## Add a sample

1. Write the code in a file under `test/doc_samples/`, as a top-level function whose parameters are the names that the prose has introduced. Put `// #region <name>` and `// #endregion` around the lines the reader sees:

   <!-- sample: shown, it shows the markers of this tool -->
   ```dart
   import 'dart:typed_data';

   import 'package:cellar/cellar.dart';

   Future<void> write(Cellar cellar, Uint8List bytes) async {
     // #region write
     await cellar.write('recipes/plum-jam', bytes);
     // #endregion
   }
   ```

2. In the document, write an empty fence that names the region:

   ````markdown
   ```dart @example /test/doc_samples/readme.dart#write
   ```
   ````

3. Run `make doc-samples-write`. It fills the fence.
4. For a file under `test/doc_samples/run/`, call the function from a test and assert on what it does.
5. Run `make check`.

To change a sample, edit the file and run `make doc-samples-write`. An edit of the fence is refused by `check` and replaced by `write`.

## Choose the folder

The folder of the file says how far its samples are proven, and the reader sees it in the fence's path.

| The file is in | What proves the sample |
|---|---|
| `test/doc_samples/` | the package's analyzer |
| `test/doc_samples/run/` | the analyzer, and a test that calls the function |
| `test/doc_samples/web/` | the analyzer, and one dart2js build over the folder (`web`) |
| `example/` | whatever proves the example |
| `lib/` | it is the library |

A sample that imports a package the root package does not have needs a `test/doc_samples/pubspec.yaml`, which makes the folder a package of its own.

## The fence line

`@example <path>` quotes a whole file, and `@example <path>#<region>` a region. A path that starts with `/` starts at the package root; any other path starts at the document's folder. Nothing else may stand on the line.

A fence has three or more backticks or tildes. It may stand in a list item, in a block quote and inside `<details>`. A fence inside an HTML comment is not a fence.

## The markers in a file

| Line | Meaning |
|---|---|
| `// #region <name>` | the region starts on the next line |
| `// #endregion` | the region opened last ends; `// #endregion <name>` ends that one |
| `<code> // #hide`, or `// #hide` alone | the page does not show this line |

- A region marker stands on a line of its own.
- A region may be opened again after it is closed. Its parts are joined in the order of the file, so one region can hold the imports at the top and the statements in a function.
- **Each part loses the indentation that its own lines share, and then the parts are joined.** `package:snippets` 0.9.0 uses the same markers but joins the parts first and strips once, so after an import at column 0 the statements stay indented there.
- Marker lines and hidden lines are never shown, also when a fence quotes the whole file. A hidden line counts for no indentation.

Every run prints each hidden line, because a sample may compile only thanks to one.

## A sample that is not proven

A Dart fence with no source needs a reason. The reason stands in a comment, on one line:

| Comment | Where | Meaning |
|---|---|---|
| `<!-- sample: shown, <reason> -->` | on the line above a fence | this sample is not proven |
| `<!-- samples: shown, <reason> -->` | once in a document | no sample without a source in this document is proven |
| `<!-- samples: layout free, <reason> -->` | once in a document | the layout rule does not hold in this document |

Every run prints these with their reasons.

## Commands

Run from the package root:

```sh
bash tool/ci_tool.sh tool/doc_samples/doc_samples.sh <command>
```

| Command | What it does |
|---|---|
| `check [--only <doc>...]` | applies the rules below; it starts no analyzer and no compiler |
| `write [--dry-run] [--only <doc>...]` | fills every fence that has a source and changes nothing else; `--dry-run` prints a unified diff in place of the change, and exits 1 when there is one |
| `list [--json]` | prints every fence: document, line, language, source, region, level and, with `--json`, the text |
| `web` | compiles every file under `test/doc_samples/web/` in one dart2js build; run `dart pub get` first |

The tool reads every `*.md` that git tracks. `--only` limits the documents it judges or fills; a region still counts as quoted when another document quotes it. `$DART` names the Dart command, 3.12.2 or newer, and may be a word list (`fvm dart`).

Exit codes: 0 is clean, 1 means findings, 2 means a usage error or that the tool cannot do its work.

## The rules of `check`

| Rule | Refuses |
|---|---|
| language | a fence with no language; a fence that is never closed; a plain-text fence that holds Dart |
| source | a Dart fence with no `@example` and no reason; a fence line or a comment that the tool cannot read; a comment with no reason or with no Dart fence under it |
| equal | a fence whose text is not its region's |
| exists | a source outside the folders above; a missing file or region; region markers that do not pair |
| quoted | a region under `test/doc_samples/` that no document quotes |
| runs | a top-level function under `test/doc_samples/run/` that no Dart file under `test/`, outside `test/doc_samples/`, names |
| layout | in a Dart fence, a line of more than 80 columns, or a `//` comment after code |

Two rules match text and see only that much:

- A plain-text fence (`text`, `txt`, `plain` or `plaintext`) "holds Dart" when one line starts with `import '` and one line holds `await `. A fence of any other language is not judged.
- The runs rule is a match of the function's name in the code of the tests, outside comments and strings, so it cannot see whether that code calls this function, or another thing of the same name, or asserts anything. Give a sample function a name of its own. A helper that no test calls belongs in a file outside `run/`.

`web` relies on dart2js, which checks the JS interop of every library it reads, also in a function that nothing calls.

## Not yet

Proving a migration guide's samples against the published releases they are about.
