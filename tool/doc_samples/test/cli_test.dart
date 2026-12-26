/// The program from end to end: each rule on its fixture package, `write`,
/// `list`, `web`, and what the program answers when it cannot do its work.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  group('check', () {
    for (final rule in [
      'clean',
      'language',
      'source',
      'equal',
      'exists',
      'quoted',
      'runs',
      'layout',
    ]) {
      test(rule, () => expectTranscript(rule));
    }

    test('reads no document that git does not track', () {
      final package = copyFixture('clean');
      File('${package.path}/NOTES.md').writeAsStringSync('```\nno\n```\n');
      expect(runTool(package, ['check']).exitCode, 0);
      git(package, ['add', '-A']);
      expect(runTool(package, ['check']).exitCode, 1);
    });

    test('judges a new sample file before git tracks it', () {
      final package = copyFixture('clean');
      File(
        '${package.path}/test/doc_samples/new.dart',
      ).writeAsStringSync('// #region new\n// #endregion\n');
      final result = runTool(package, ['check']);
      expect(result.stdout, contains('no document quotes the region `new`'));
    });
  });

  group('write', () {
    test('fills the bodies of the fences and nothing else', () {
      final package = expectTranscript('write');
      expect(
        File('${package.path}/README.md').readAsStringSync(),
        File('$fixtures/write.expected.md').readAsStringSync(),
      );
    });

    test('the diff of a dry run, applied, is what a write does', () {
      final package = copyFixture('write');
      final guide = File('${package.path}/docs/GUIDE.md');
      // A last line with no newline, inside the last hunk.
      guide.writeAsStringSync(
        '${guide.readAsStringSync()}\n'
        '```dart @example /test/doc_samples/readme.dart#open\n```',
      );
      final before = guide.readAsStringSync();
      final dry = runTool(package, [
        'write',
        '--dry-run',
        '--only',
        'docs/GUIDE.md',
      ]);
      expect(guide.readAsStringSync(), before);
      final output = dry.stdout as String;
      final patch = File('${package.path}/dry.diff')
        ..writeAsStringSync(output.substring(0, output.indexOf('Shown and')));
      runTool(package, ['write', '--only', 'docs/GUIDE.md']);
      final written = guide.readAsStringSync();
      expect(written, isNot(before));
      guide.writeAsStringSync(before);
      git(package, ['apply', patch.path]);
      expect(guide.readAsStringSync(), written);
    });

    test('keeps the line ends and the byte order mark of a document', () {
      final package = copyFixture('clean');
      final readme = File('${package.path}/README.md');
      const fence = '```dart @example /test/doc_samples/run/readme.dart#put';
      readme.writeAsStringSync('\uFEFF# Put\r\n\r\n$fence\r\n```\r\n');
      expect(runTool(package, ['write', '--only', 'README.md']).exitCode, 0);
      expect(
        readme.readAsBytesSync(),
        utf8.encode(
          "\uFEFF# Put\r\n\r\n$fence\r\nawait pantry.put('plum jam');\r\n"
          '```\r\n',
        ),
      );
    });

    test('changes nothing the second time', () {
      final package = copyFixture('clean');
      final result = runTool(package, ['write', '--dry-run']);
      expect(result.exitCode, 0);
      expect(result.stdout, startsWith('Shown and not proven:'));
    });
  });

  test('list --json gives every fence with its place, source and level', () {
    final result = runTool(copyFixture('clean'), ['list', '--json']);
    expect(result.exitCode, 0);
    final fences = (jsonDecode(result.stdout as String) as List<Object?>)
        .cast<Map<String, Object?>>();
    expect(
      [
        for (final fence in fences)
          '${fence['document']}:${fence['line']} ${fence['language']} '
              '${fence['level']} ${fence['source']} ${fence['region']}',
      ],
      [
        'README.md:5 yaml not dart null null',
        'README.md:10 dart compiles test/doc_samples/readme.dart open',
        'README.md:22 dart runs test/doc_samples/run/readme.dart put',
        'README.md:36 dart example example/main.dart null',
        'README.md:43 dart shown null null',
        'docs/SKETCHES.md:6 dart shown null null',
        'docs/SKETCHES.md:10 dart library lib/pantry.dart pantry',
      ],
    );
    expect(fences[2]['text'], "await pantry.put('plum jam');\n");
  });

  group('web', () {
    Directory resolved() {
      final package = copyFixture('web');
      File('${package.path}/.dart_tool/package_config.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"configVersion": 2, "packages": []}');
      return package;
    }

    File sample(Directory package, String name) =>
        File('${package.path}/test/doc_samples/web/$name');

    test('fails on a JS interop error in a function nothing calls', () {
      final package = resolved();
      final bad = runTool(package, ['web']);
      expect(bad.exitCode, 1);
      expect(
        '${bad.stdout}${bad.stderr}',
        allOf(
          contains('test/doc_samples/web/uncalled.dart:4:15'),
          contains('DateTime'),
        ),
      );

      sample(package, 'uncalled.dart').deleteSync();
      final good = runTool(package, ['web']);
      expect(good.exitCode, 0, reason: '${good.stdout}${good.stderr}');
      expect(
        good.stdout,
        contains('doc_samples: test/doc_samples/web/ compiles, 2 files'),
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('needs a resolved package: the samples\' own when there is one', () {
      final package = resolved();
      File(
        '${package.path}/test/doc_samples/pubspec.yaml',
      ).writeAsStringSync('name: samples\n');
      final result = runTool(package, ['web']);
      expect(result.exitCode, 2);
      expect(
        result.stderr,
        contains('test/doc_samples/.dart_tool/package_config.json is missing'),
      );
    });

    test('is no pass when the folder is empty', () {
      final result = runTool(copyFixture('clean'), ['web']);
      expect(result.exitCode, 2);
      expect(result.stderr, contains('there is nothing to build'));
    });
  });

  group('exits 2 and says why', () {
    for (final (args, message) in [
      (<String>[], 'usage: doc_samples <command>'),
      (['prove'], 'no command `prove`'),
      (['check', '--dry-run'], 'no option `--dry-run` here'),
      (['check', 'README.md'], 'no option `README.md` here'),
      (['list', '--only', 'README.md'], 'no option `--only` here'),
      (['check', '--only'], '--only needs a document'),
      (['check', '--only', 'GONE.md'], 'GONE.md is no Markdown document'),
    ]) {
      test('on `${args.join(' ')}`', () {
        final result = runTool(copyFixture('runs'), args);
        expect(result.exitCode, 2);
        expect(result.stderr, contains(message));
        expect(result.stdout, isEmpty);
      });
    }

    test('in a folder with no document', () {
      final package = copyFixture('runs');
      git(package, ['rm', '-q', '-f', 'README.md']);
      final result = runTool(package, ['check']);
      expect(result.exitCode, 2);
      expect(result.stderr, contains('git lists no Markdown document here'));
    });

    test('outside a git repository', () {
      final package = copyFixture('runs');
      Directory('${package.path}/.git').deleteSync(recursive: true);
      final result = runTool(package, ['check']);
      expect(result.exitCode, 2);
      expect(result.stderr, contains('git cannot list the files'));
    });
  });
}
