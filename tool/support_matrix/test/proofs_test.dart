@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:support_matrix/src/model.dart';
import 'package:test/test.dart';

/// A model with one check on one world: [check] is the body of the check `t`
/// after its title, [more] other checks.
String model(String check, {String more = '', String top = "unread: ['docs/']"}) => '''
runners:
  m1: { title: here, at: { where: here } }
$top
checks:
  t: { group: pkg, title: T, world: w, timeout_minutes: 5, $check }
$more
worlds:
  w:
    factors:
      check: { from: check }
      where: { from: runner, values: [here] }
rows:
  - { cell: w/t/here, runner: m1, timeout_minutes: 5 }
''';

final String script = File('bin/support_matrix.dart').absolute.path;

/// A temporary git repository holding [yaml] as its model, a Makefile whose
/// targets are `t` and `writes`, a tracked `data/list.txt` and `docs/a.md`, and
/// [files].
Directory repo(String yaml, {Map<String, String> files = const <String, String>{}}) {
  final Directory dir = Directory.systemTemp.createTempSync('proofs_');
  addTearDown(() => dir.deleteSync(recursive: true));
  final Map<String, String> all = <String, String>{
    'support.yaml': yaml,
    'Makefile': 't:\n\t@true\nwrites:\n\t@true\n',
    'data/list.txt': 'one\n',
    'docs/a.md': 'text\n',
    ...files,
  };
  for (final MapEntry<String, String> entry in all.entries) {
    final File file = File('${dir.path}/${entry.key}');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(entry.value);
  }
  for (final List<String> args in <List<String>>[
    <String>['init', '-q'],
    <String>['add', '-A'],
  ]) {
    expect(Process.runSync('git', args, workingDirectory: dir.path).exitCode, 0);
  }
  return dir;
}

ProcessResult run(Directory dir, String command) => Process.runSync(
      Platform.resolvedExecutable,
      <String>[script, command, '--model', 'support.yaml'],
      workingDirectory: dir.path,
    );

/// The error lines of `check` whose problem is one of the proof problems.
List<String> proofErrors(Directory dir) => '${run(dir, 'check').stderr}'
    .split('\n')
    .where((String line) => RegExp(
            r'^ERROR (no-kind|no-writer|unknown-writer|untracked-data|unread-data|doc-unread|no-release-workflow):')
        .hasMatch(line))
    .toList();

String? kindOfError(String line) =>
    RegExp(r'^ERROR ([a-z-]+):').firstMatch(line)?.group(1);

List<String?> problems(String check,
        {Map<String, String> files = const <String, String>{},
        String top = "unread: ['docs/']"}) =>
    proofErrors(repo(model(check, top: top), files: files))
        .map(kindOfError)
        .toList();

/// The lines of the proof table of the document.
List<String> table(Directory dir) {
  final String doc = '${run(dir, 'doc').stdout}';
  final List<String> lines = doc.split('\n');
  final int start = lines.indexOf('## Proofs');
  return lines.sublist(start + 2, lines.indexOf('', start + 2));
}

const String release = '''
on: { push: {} }
jobs:
  ship:
    runs-on: ubuntu-24.04
    steps:
      - run: make RELEASE=out t
''';

void main() {
  group('no-kind', () {
    test('a check that states nothing', () {
      expect(problems('keys: {}'), <String>['no-kind']);
    });
    test('a kind with no subject', () {
      final List<String> errors =
          proofErrors(repo(model('kind: lint')));
      expect(errors.single,
          'ERROR no-kind: checks.t: states no subject; give it kind: and subject:, or name its proofs in proves:');
    });
    test('a proof of proves, and an empty proves', () {
      expect(problems('proves: [ { name: a, subject: source } ]'),
          <String>['no-kind']);
      expect(problems('proves: []'), <String>['no-kind']);
    });
    test('a local check says what it proves too', () {
      final Directory dir = repo(model('kind: test, subject: product',
          more: '  d: { local: "a phone" }'));
      expect(proofErrors(dir).single, startsWith('ERROR no-kind: checks.d:'));
    });
  });

  group('writers', () {
    test('a sync and a budget proof name one', () {
      expect(
          problems(
              'proves: [ { name: a, kind: sync, subject: source }, { name: b, kind: budget, subject: product } ]'),
          <String>['no-writer', 'no-writer']);
    });
    test('the Makefile has the writer', () {
      expect(problems('kind: sync, subject: source, write: writes'), isEmpty);
      final List<String> errors = proofErrors(
          repo(model('kind: sync, subject: source, write: missing')));
      expect(errors.single,
          startsWith('ERROR unknown-writer: checks.t.write: make cannot run "missing"'));
    });
  });

  group('data', () {
    test('a file git does not track', () {
      expect(problems('kind: lint, subject: source, data: [data/none.txt]'),
          <String>['untracked-data']);
      expect(problems('kind: lint, subject: source, data: [data/list.txt, data]'),
          isEmpty);
    });
    test('a file the rows delete, unless the check keeps it', () {
      expect(problems('kind: lint, subject: source, data: [docs/a.md]'),
          <String>['unread-data']);
      expect(
          problems(
              'kind: lint, subject: source, data: [docs/a.md], keys: { unread: keep }'),
          isEmpty);
    });
  });

  group('a proof of a doc', () {
    test('needs a row that keeps the unread files', () {
      expect(problems('kind: lint, subject: doc'), <String>['doc-unread']);
      expect(problems('kind: lint, subject: doc, keys: { unread: keep }'), isEmpty);
    });
    test('asks nothing of a model that deletes nothing', () {
      expect(problems('kind: lint, subject: doc', top: ''), isEmpty);
    });
  });

  group('a proof of an artifact', () {
    const String check = 'kind: lint, subject: artifact';
    test('needs a release workflow to be found', () {
      expect(problems(check), <String>['no-release-workflow']);
      expect(
          problems(check, files: <String, String>{
            '.github/workflows/checks.yml': release,
          }),
          <String>['no-release-workflow']);
    });

    String cell(String workflow, {String name = 't', String yaml = check}) {
      final Directory dir = repo(
          model(yaml).replaceAll('  t: {', '  $name: {').replaceAll('w/t/', 'w/$name/'),
          files: <String, String>{'.github/workflows/release.yml': workflow});
      expect(proofErrors(dir), isEmpty);
      return table(dir).last.split(' | ').last.replaceAll(' |', '');
    }

    test('lists the workflow that runs the target', () {
      expect(cell(release), '`.github/workflows/release.yml`');
    });
    test('says when no release job runs it', () {
      expect(cell(release.replaceAll('make RELEASE=out t', 'make other')),
          'no release job runs it');
    });
    test('fills the matrix of the job', () {
      const String workflow = '''
jobs:
  compile:
    strategy:
      matrix:
        include:
          - { name: linux }
    steps:
      - uses: whuppi/ci/actions/row@v1
        with:
          row: '{"make":"compile-\${{ matrix.name }}"}'
''';
      expect(cell(workflow, name: 'compile-linux'),
          '`.github/workflows/release.yml`');
      expect(cell(workflow, name: 'compile-mac'), 'no release job runs it');
    });
    test('reads the make of with and of a row taken from the matrix', () {
      const String workflow = '''
jobs:
  a:
    strategy: { matrix: { include: [ { make: t } ] } }
    steps:
      - uses: whuppi/ci/actions/row@v1
        with: { row: '\${{ toJSON(matrix) }}' }
''';
      expect(cell(workflow), '`.github/workflows/release.yml`');
    });
  });

  group('the table', () {
    test('names each proof, its facts, its check and its rows', () {
      final Directory dir = repo(model(
          'proves: [ { name: a, kind: sync, subject: source, data: [data/list.txt], write: writes }, { name: b, kind: lint, subject: source } ]'));
      expect(table(dir), <String>[
        '| Proof | Kind | Subject | Data | Writer | Check | Rows |',
        '|---|---|---|---|---|---|---|',
        '| `a` | sync | source | `data/list.txt` | `writes` | `t` | pkg: T (here) |',
        '| `b` | lint | source |  |  | `t` | pkg: T (here) |',
      ]);
    });
  });

  group('the model refuses', () {
    void refused(String check, String message) {
      expect(
          () => parseModel(model(check)),
          throwsA(isA<FormatException>()
              .having((FormatException e) => e.message, 'message', message)));
    }

    test('a word outside a list', () {
      refused('kind: speed, subject: source',
          'checks.t.kind: "speed" is not a kind (build, test, lint, sync, budget, outside)');
      refused('kind: lint, subject: network',
          'checks.t.subject: "network" is not a subject (source, product, artifact, doc)');
    });
    test('a kind beside proves', () {
      refused('kind: lint, proves: []',
          'checks.t.kind: a check has kind and subject or proves, not both');
    });
    test('two proofs with one name', () {
      refused(
          'proves: [ { name: a, kind: lint, subject: source }, { name: a, kind: lint, subject: source } ]',
          'checks.t.proves[1].name: "a" is listed twice');
    });
    test('a data path outside the repository', () {
      refused('kind: lint, subject: source, data: [../x]',
          'checks.t.data: "../x" is not a path inside the repository');
    });
  });
}
