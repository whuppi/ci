import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/generate.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';
import 'ranges_test.dart' show expectAccepted, expectPath, lockOf, rangesTop;

final String _script = File('bin/support_matrix.dart').absolute.path;

const String _claims = 'claims:\n  - { target: C, range: s }\n';

/// A model with a document, a claim and the [docLink] text after them.
String linked(String docLink, {String claims = _claims, String doc = 'doc: docs/SUPPORT.md\n'}) =>
    '$rangesTop$doc$claims$docLink${smallModel(extra: '    view: [a]')}';

String _readme(String yaml, String? pubspec) {
  final Model model = parseModel(yaml);
  return generateBlocks(model, const <RunRow>[], lockOf(model), pubspec)
      .blocks['readme']!;
}

const String _table = '''
| Target | Architectures | Supported versions | May also run from |
|---|---|---|---|
| C | Arm64 | 15.6 and newer |  |
''';

void main() {
  group('doc_link', () {
    test('a stable version links to the page at its tag', () {
      expect(
        _readme(linked('doc_link: { repository: "https://github.com/o/r" }\n'),
            'name: p\nversion: 1.2.3\n'),
        '$_table\n'
        'Every cell, its proof and its command: '
        '[docs/SUPPORT.md](https://github.com/o/r/blob/v1.2.3/docs/SUPPORT.md)\n',
      );
    });

    test('a pre-release version is kept whole in the tag', () {
      expect(
        _readme(linked('doc_link: { repository: "https://github.com/o/r" }\n'),
            'version: 1.3.0-beta.2+4\n'),
        contains('/blob/v1.3.0-beta.2+4/docs/SUPPORT.md)'),
      );
    });

    test('the repository comes from the pubspec when the model has none', () {
      expect(
        _readme(linked('doc_link: {}\n'),
            'repository: https://github.com/p/q\nversion: 2.0.0\n'),
        endsWith('[docs/SUPPORT.md](https://github.com/p/q/blob/v2.0.0/docs/SUPPORT.md)\n'),
      );
    });

    test('the model\'s repository wins over the pubspec\'s', () {
      expect(
        _readme(linked('doc_link: { repository: "https://github.com/o/r" }\n'),
            'repository: https://github.com/p/q\nversion: 2.0.0\n'),
        contains('(https://github.com/o/r/blob/v2.0.0/'),
      );
    });

    for (final String ending in <String>['/', '.git', '.git/']) {
      test('a repository ending in "$ending" is cleaned before the link', () {
        expect(
          _readme(linked('doc_link: { repository: "https://github.com/o/r$ending" }\n'),
              'version: 1.0.0\n'),
          endsWith('(https://github.com/o/r/blob/v1.0.0/docs/SUPPORT.md)\n'),
        );
        expect(
          _readme(linked('doc_link: {}\n'),
              'repository: https://github.com/o/r$ending\nversion: 1.0.0\n'),
          endsWith('(https://github.com/o/r/blob/v1.0.0/docs/SUPPORT.md)\n'),
        );
      });
    }

    for (final String bad in <String>[
      'http://github.com/o/r',
      'https://gitlab.com/o/r',
      'https://github.com/o/r/tree/main',
      'https://github.com/o',
      'https://github.com/o/r?x=1',
      'https://github.com/o/r#top',
    ]) {
      test('the repository "$bad" is refused', () {
        expect(
          () => _readme(linked('doc_link: { repository: "$bad" }\n'), 'version: 1.0.0\n'),
          throwsA(isA<FormatException>().having((FormatException e) => e.message,
              'message', allOf(startsWith('doc_link.repository: '), contains('https://github.com/<owner>/<repo>')))),
        );
        expect(
          () => _readme(linked('doc_link: {}\n'), 'repository: $bad\nversion: 1.0.0\n'),
          throwsA(isA<FormatException>().having((FormatException e) => e.message,
              'message', allOf(startsWith('doc_link: '), contains('https://github.com/<owner>/<repo>')))),
        );
      });
    }

    test('no repository anywhere is a FormatException at doc_link', () {
      expect(
        () => _readme(linked('doc_link: {}\n'), 'version: 1.0.0\n'),
        throwsA(isA<FormatException>()
            .having((FormatException e) => e.message, 'message', startsWith('doc_link: '))),
      );
      expect(
        () => _readme(linked('doc_link: {}\n'), null),
        throwsA(isA<FormatException>()
            .having((FormatException e) => e.message, 'message', startsWith('doc_link: '))),
      );
    });

    test('a pubspec with no version is a FormatException at doc_link', () {
      expect(
        () => _readme(linked('doc_link: { repository: "https://github.com/o/r" }\n'),
            'name: p\n'),
        throwsA(isA<FormatException>()
            .having((FormatException e) => e.message, 'message', startsWith('doc_link: '))),
      );
    });

    test('without doc_link the block is as it was', () {
      expect(_readme(linked(''), null), _table);
    });

    test('the model is checked when it is read', () {
      expectAccepted(linked('doc_link: { repository: "https://github.com/o/r" }\n'));
      expectAccepted(linked('doc_link: {}\n'));
      expectPath(linked('doc_link: { other: x }\n'), 'doc_link.other: is not a known key');
      expectPath(linked('doc_link: [a]\n'), 'doc_link: must be a map');
      expectPath(linked('doc_link: { repository: 3 }\n'), 'doc_link.repository: must be text');
      expectPath(linked('doc_link: { repository: "" }\n'), 'doc_link.repository: is empty');
      expectPath(linked('doc_link: {}\n', doc: ''), 'doc_link: needs doc');
      expectPath(linked('doc_link: {}\n', claims: ''), 'doc_link: needs claims');
    });

    test('the gate puts the pubspec\'s version in the block it prints', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_doc_link_');
      addTearDown(() => dir.deleteSync(recursive: true));
      copyTree(Directory(fixtureDir), dir);
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(
          'doc_link: { repository: "https://github.com/o/r" }\n${model.readAsStringSync()}');
      File('${dir.path}/pubspec.yaml')
          .writeAsStringSync('name: fixture\nversion: 4.5.6\n');
      final ProcessResult result = Process.runSync(
        Platform.resolvedExecutable,
        <String>[_script, 'block', 'readme', '--model', 'support.yaml'],
        workingDirectory: dir.path,
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
          result.stdout,
          '${golden('readme')}\n'
          'Every cell, its proof and its command: '
          '[docs/SUPPORT.md](https://github.com/o/r/blob/v4.5.6/docs/SUPPORT.md)\n');
    });

    test('the gate refuses a model whose doc_link has no version to read', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_doc_link_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/support.yaml')
          .writeAsStringSync(linked('doc_link: {}\n').replaceFirst('roadmap: road.md\n', ''));
      final ProcessResult result = Process.runSync(
        Platform.resolvedExecutable,
        <String>[_script, 'block', 'readme', '--model', 'support.yaml'],
        workingDirectory: dir.path,
      );
      expect(result.exitCode, 2, reason: '${result.stdout}');
      expect(result.stderr, contains('support: doc_link: '));
    });
  });
}
