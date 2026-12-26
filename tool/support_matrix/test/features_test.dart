@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// A model with two computed ranges on Chrome: [w] needs a feature, [v] none.
Model featuresModel() => parseModel('''
lock: tool/support.lock.json
ranges:
  w: { tracks: bcd/chrome, arch: "JavaScript, WebAssembly", needs_features: [feat.x] }
  v: { tracks: bcd/chrome, arch: "JavaScript" }
${smallModel()}''');

/// Compat data where `feat.x` arrived in Chrome 120.
Map<String, Object?> featureData() => <String, Object?>{
      'feat': <String, Object?>{
        'x': <String, Object?>{
          '__compat': <String, Object?>{
            'support': <String, Object?>{
              'chrome': <String, Object?>{'version_added': '120'},
            },
          },
        },
      },
    };

/// A temporary folder holding the compat data of [featureData], with a second
/// feature, and a model whose one computed range needs a feature.
Directory lockedCopy() {
  final Directory dir = Directory.systemTemp.createTempSync('features_');
  addTearDown(() => dir.deleteSync(recursive: true));
  final Map<String, Object?> data = featureData();
  final Map<String, Object?> feat = data['feat']! as Map<String, Object?>;
  feat['y'] = feat['x'];
  data['__meta'] = <String, Object?>{'version': '1.0.0'};
  File('${dir.path}/bcd.json').writeAsStringSync(jsonEncode(data));
  writeModel(dir);
  return dir;
}

void writeModel(Directory dir,
    {String needs = ', needs_features: [feat.x]', String arch = 'JavaScript'}) {
  File('${dir.path}/support.yaml').writeAsStringSync("""
lock: support.lock.json
ranges:
  w: { tracks: bcd/chrome, arch: "$arch"$needs }
runners:
  m1: { title: here, at: { where: here } }
checks:
  t: { group: pkg, title: T, world: w, kind: test, subject: product, timeout_minutes: 5 }
worlds:
  w:
    factors:
      check: { from: check }
      where: { from: runner, values: [here] }
rows:
  - { cell: w/t/here, runner: m1, timeout_minutes: 5 }
""");
}

ProcessResult tool(Directory dir, List<String> args) => Process.runSync(
      Platform.resolvedExecutable,
      <String>[
        File('bin/support_matrix.dart').absolute.path,
        ...args,
        '--model',
        'support.yaml',
      ],
      workingDirectory: dir.path,
    );

void main() {
  group('a lock with features', () {
    Directory written() {
      final Directory dir = lockedCopy();
      final ProcessResult locked =
          tool(dir, <String>['lock', '--bcd', 'bcd.json']);
      expect(locked.exitCode, 0, reason: '${locked.stderr}');
      expect(File('${dir.path}/support.lock.json').readAsStringSync(),
          contains('"feat.x": "120"'));
      return dir;
    }

    test('is current for write and check when nothing changed', () {
      final Directory dir = written();
      final ProcessResult write = tool(dir, <String>['write']);
      expect(write.exitCode, 0, reason: '${write.stderr}');
      final ProcessResult check = tool(dir, <String>['check']);
      expect(check.exitCode, 0, reason: '${check.stderr}');
    });

    for (final (String name, String needs, String arch)
        in <(String, String, String)>[
      ('a feature is added', ', needs_features: [feat.x, feat.y]', 'JavaScript'),
      ('a feature is replaced', ', needs_features: [feat.y]', 'JavaScript'),
      ('the list is removed', '', 'JavaScript'),
      ('the range changes otherwise', ', needs_features: [feat.x]', 'WebAssembly'),
    ]) {
      test('is stale when $name', () {
        final Directory dir = written();
        writeModel(dir, needs: needs, arch: arch);
        final ProcessResult check = tool(dir, <String>['check']);
        expect(check.exitCode, 1);
        expect('${check.stderr}', contains('ERROR stale-lock'));
      });
    }
  });

  group('needs_features', () {
    test('a feature raises its own range\'s floor and no other range\'s', () {
      final Model model = featuresModel();
      final List<Problem> problems = <Problem>[];
      final Lock lock = Lock(
        'ref',
        const <String, Map<String, String>>{},
        <String, RangeFacts>{
          'w': RangeFacts(
            phrase: '',
            arch: 'JavaScript, WebAssembly',
            features: featureVersions(model.ranges['w']!, 'w', featureData(), problems),
          ),
          'v': const RangeFacts(phrase: '', arch: 'JavaScript'),
        },
      );
      expect(problems, isEmpty);
      expect(effectiveFloor(model, lock, 'w'), '120');
      expect(effectiveFloor(model, lock, 'v'), isNull);
    });

    test('a feature the data lacks is a no-data problem of its range', () {
      final Model model = featuresModel();
      final List<Problem> problems = <Problem>[];
      featureVersions(model.ranges['w']!, 'w', <String, Object?>{}, problems);
      expect(<String>[for (final Problem p in problems) p.kind], <String>['no-data']);
    });

    test('an empty list, a key with a space and a repeated key are refused', () {
      for (final (String ranges, String message) in <(String, String)>[
        ('  w: { tracks: bcd/chrome, needs_features: [] }',
            'ranges.w.needs_features: needs a non-empty list of compat keys'),
        ('  w: { tracks: bcd/chrome, needs_features: [a b] }',
            'ranges.w.needs_features[0]: "a b" is not a compat key'),
        ('  w: { tracks: bcd/chrome, needs_features: [a, a] }',
            'ranges.w.needs_features[1]: "a" is listed twice'),
      ]) {
        expect(
          () => parseModel('lock: tool/support.lock.json\nranges:\n$ranges\n${smallModel()}'),
          throwsA(isA<FormatException>()
              .having((FormatException e) => e.message, 'message', message)),
        );
      }
    });
  });
}
