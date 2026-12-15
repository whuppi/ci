import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'package:support_matrix/src/verdict.dart';

/// A model whose factor `cpu` is listed by the card of `a1`, and whose rule
/// is [rule], with [rows] (each a flow map) run on the `m1` runner.
String judgedModel({
  String listed = '{ by: a, of: { a1: android } }',
  String rule = '{ at: { a: a1 }, verdict: upstream, why: the card promises it }',
  List<String> rows = const <String>[],
}) =>
    '''
roadmap: road.md
lock: tool/support.lock.json
runners:
  m1: { title: here, at: { where: here } }
checks:
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
ranges:
  android: { flutter: Android, tracks: native/android }
  ios: { flutter: iOS, tracks: native/ios }
worlds:
  w:
    factors:
      check: { from: check }
      a: { arg: A, values: [a1, a2] }
      cpu:
        listed: $listed
        values: [x64, arm64, arm32]
    verdicts:
      - $rule
      - { at: { a: a2 }, verdict: todo, why: other, roadmap: known item }
rows:${rows.isEmpty ? ' []' : '\n${rows.map((String r) => '  - $r').join('\n')}'}
''';

WorldReport judgeText(String text, {List<String>? Function(String card)? listedWords}) {
  final Model model = parseModel(text);
  return judge(
    model.worlds.single,
    deriveRows(model).rows,
    'known item',
    listedWords: listedWords,
  );
}

List<String> unlisted(WorldReport report) => <String>[
      for (final Problem p in report.problems)
        if (p.kind == 'by-unlisted') p.message,
    ];

void expectError(String text, String message) {
  expect(
    () => parseModel(text),
    throwsA(isA<FormatException>().having(
      (FormatException e) => e.message,
      'message',
      message,
    )),
  );
}

void main() {
  group('the listed key in the model', () {
    test('a factor takes the card its values are listed in', () {
      final Factor cpu = parseModel(judgedModel())
          .worlds
          .single
          .factors
          .firstWhere((Factor f) => f.name == 'cpu');
      expect(cpu.listed?.by, 'a');
      expect(cpu.listed?.of, <String, String>{'a1': 'android'});
    });

    test('a from: check factor has no listed', () {
      expectError(
        judgedModel().replaceFirst(
          '      check: { from: check }',
          '      check: { from: check, listed: { by: a, of: { a1: android } } }',
        ),
        'worlds.w.factors.check.listed: a from: check factor has no listed',
      );
    });

    test('listed is a map with by and of, not a range name', () {
      expectError(
        judgedModel(listed: 'android'),
        'worlds.w.factors.cpu.listed: must be a map with by and of',
      );
    });

    test('a listed range must be a flutter card, and names the one that is not', () {
      expectError(
        judgedModel(listed: '{ by: a, of: { a1: dart-macos } }').replaceFirst(
          '  ios: { flutter: iOS, tracks: native/ios }',
          '  ios: { flutter: iOS, tracks: native/ios }\n'
              '  dart-macos: { stated: "15, 26, 27", arch: "x64, Arm64", source: "https://example.org/d" }',
        ),
        'worlds.w.factors.cpu.listed.of.a1: "dart-macos" is not a range of a flutter: card',
      );
    });

    test('a listed range that does not exist is named', () {
      expectError(
        judgedModel(listed: '{ by: a, of: { a1: nowhere } }'),
        'worlds.w.factors.cpu.listed.of.a1: there is no range "nowhere"',
      );
    });

    test('a listed value must be a value of the factor it is chosen by', () {
      expectError(
        judgedModel(listed: '{ by: a, of: { zz: android } }'),
        'worlds.w.factors.cpu.listed.of: "zz" is not a value of "a"',
      );
    });

    test('a listed by names another factor of the world', () {
      expectError(
        judgedModel(listed: '{ by: q, of: { a1: android } }'),
        'worlds.w.factors.cpu.listed.by: the world has no other factor "q"',
      );
    });
  });

  group('cardWords', () {
    test('lists the architectures of a card, lower-cased', () {
      expect(cardWords('x64, Arm32, Arm64'), <String>['x64', 'arm32', 'arm64']);
    });

    test('drops a parenthesised note, which is not an architecture', () {
      expect(
        cardWords('JavaScript, WebAssembly (147+ with opt-in)'),
        <String>['javascript', 'webassembly'],
      );
      expect(cardWords('x64 (beta), Arm64'), <String>['x64', 'arm64']);
    });

    test('an empty card lists nothing', () {
      expect(cardWords(''), <String>[]);
    });
  });

  group('by-unlisted', () {
    final List<String> arm64Only = cardWords('Arm64');

    test('a value the card lists is no problem', () {
      final WorldReport report = judgeText(
        judgedModel(),
        listedWords: (String card) => cardWords('x64, Arm32, Arm64'),
      );
      expect(unlisted(report), isEmpty);
    });

    test('an upstream cell whose value the card does not list, once per value', () {
      final WorldReport report = judgeText(
        judgedModel(),
        listedWords: (String card) => arm64Only,
      );
      expect(unlisted(report), <String>[
        'w/t/a1/x64: cpu x64 is not in the card "android", which lists arm64',
        'w/t/a1/arm32: cpu arm32 is not in the card "android", which lists arm64',
      ]);
    });

    test('an argued cell is checked against its own card', () {
      final WorldReport report = judgeText(
        judgedModel(
          rule: '{ at: { a: a1 }, verdict: argued, why: the card promises it, rests_on: { a: a2 } }',
          listed: '{ by: a, of: { a1: android, a2: ios } }',
        ),
        listedWords: (String card) => card == 'android' ? arm64Only : null,
      );
      expect(unlisted(report), hasLength(2));
    });

    test('a run by cell does not refute its argued cell through its own card', () {
      final WorldReport report = judgeText(
        judgedModel(
          rule: '{ at: { a: a1 }, verdict: argued, why: the card promises it, rests_on: { a: a2 } }',
          listed: '{ by: a, of: { a1: android, a2: ios } }',
          rows: <String>[
            '{ cell: w/t/a2/x64, runner: m1, timeout_minutes: 5 }',
            '{ cell: w/t/a2/arm32, runner: m1, timeout_minutes: 5 }',
          ],
        ),
        listedWords: (String card) => card == 'android'
            ? cardWords('x64, Arm32, Arm64')
            : arm64Only,
      );
      expect(unlisted(report), isEmpty);
    });

    test('a run cell is not checked: its machine ran it', () {
      final WorldReport report = judgeText(
        judgedModel(rows: <String>['{ cell: w/t/a1/arm32, runner: m1, timeout_minutes: 5 }']),
        listedWords: (String card) => arm64Only,
      );
      expect(unlisted(report), <String>[
        'w/t/a1/x64: cpu x64 is not in the card "android", which lists arm64',
      ]);
    });

    test('no card words, no check: a range missing from the lock or no lock at all', () {
      expect(unlisted(judgeText(judgedModel())), isEmpty);
      expect(
        unlisted(judgeText(judgedModel(), listedWords: (String card) => null)),
        isEmpty,
      );
    });
  });

  group('a lock that a listed card is missing from', () {
    test('a card the lock lacks is a stale-lock naming it, once', () {
      final Model model = parseModel(judgedModel());
      final Lock lock = Lock(
        'ref',
        <String, Map<String, String>>{},
        <String, RangeFacts>{'ios': const RangeFacts(phrase: '', arch: 'Arm64')},
      );
      final List<Problem> problems =
          listedLockProblems(model, lock, 'other/support.lock.json');
      expect(problems.map((Problem p) => p.kind), <String>['stale-lock']);
      expect(problems.single.message,
          'other/support.lock.json: the lock has no range "android", which a listed factor names; run lock');
    });

    test('a lock with every listed card has no problem', () {
      final Model model = parseModel(judgedModel());
      final Lock lock = Lock(
        'ref',
        <String, Map<String, String>>{},
        <String, RangeFacts>{'android': const RangeFacts(phrase: '', arch: 'Arm64')},
      );
      expect(listedLockProblems(model, lock, 'tool/support.lock.json'), isEmpty);
    });

    test('a model with no lock file is a missing-lock naming the file', () {
      final Directory dir = Directory.systemTemp.createTempSync('listed_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/support.yaml').writeAsStringSync(judgedModel());
      final ProcessResult result = Process.runSync(
        Platform.resolvedExecutable,
        <String>[File('bin/support_matrix.dart').absolute.path, 'check', '--model', 'support.yaml'],
        workingDirectory: dir.path,
      );
      expect(result.stderr, contains('ERROR missing-lock: tool/support.lock.json: the file does not exist'));
      expect(result.exitCode, isNot(0));
    });
  });
}
