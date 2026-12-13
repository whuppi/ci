import 'package:test/test.dart';

import 'package:support_matrix/src/generate.dart';
import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// Two stated ranges: `r` is `20.04 to 24.04`, `s` is `15.6 and newer`.
const String rangesTop = '''
ranges:
  r: { stated: "20.04 to 24.04", arch: "x64", source: "https://example.org" }
  s: { stated: "15.6 and newer", arch: "Arm64", source: "https://example.org" }
''';

/// A small model with the ranges above in front.
String ranged({
  String factors = '''
      a: { arg: A, values: [a1, a2] }
      b: { arg: B, values: [b1, b2] }
      c: { arg: C, values: [c1, c2] }''',
  String checks = '  t: { kind: pkg, label: T, world: w, timeout: 5 }',
  String runners = '  m1: { label: here, at: { where: here } }',
  List<String> rows = const <String>[],
  String top = '',
}) =>
    '$rangesTop$top${smallModel(factors: factors, checks: checks, runners: runners, rows: rows)}';

/// A row on the cell of a world with the one free factor `a`.
String oneFactor(String a, {String runner = 'm1'}) =>
    '{ cell: w/t/$a, runner: $runner, timeout: 5 }';

Lock lockOf(Model model) => buildLock(model, const <String, Map<String, String>>{}, 'ref');

void expectPath(String yaml, String path) {
  expect(
    () => parseModel(yaml),
    throwsA(isA<FormatException>()
        .having((FormatException e) => e.message, 'message', startsWith(path))),
    reason: 'path $path',
  );
}

void expectAccepted(String yaml) {
  expect(() => parseModel(yaml), returnsNormally);
}

void main() {
  group('ahead', () {
    const String runners = '''
  old: { label: old, at: { where: here }, versions: { r: "22.04" } }
  new: { label: new, at: { where: here }, versions: { r: "26.04" } }
  edge: { label: edge, at: { where: here }, versions: { r: "24.04" } }''';

    test('a runner newer than the newest of its range makes an ahead row', () {
      final Model model = parseModel(ranged(
        runners: runners,
        rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'new')],
      ));
      final RunRow row = deriveRows(model, lockOf(model)).rows.single;
      expect(row.rowClass, RowClass.ahead);
      expect(row.name, 'pkg: T (new) [ahead]');
      expect(generateBlocks(model, <RunRow>[row], lockOf(model)).blocks['matrix-ahead'],
          endsWith('timeout: 5, class: ahead }\n'));
    });

    test('a runner at the newest is not ahead', () {
      final Model model = parseModel(ranged(
        runners: runners,
        rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'edge')],
      ));
      expect(deriveRows(model, lockOf(model)).rows.single.rowClass, RowClass.base);
    });

    test('an ahead row before a supported runner leaves that row base', () {
      final Model model = parseModel(ranged(
        runners: runners,
        rows: <String>[
          smallRow('a1', 'b1', 'c1', runner: 'new'),
          smallRow('a1', 'b1', 'c1', runner: 'old'),
          smallRow('a1', 'b1', 'c1', runner: 'edge'),
        ],
      ));
      final Derived derived = deriveRows(model, lockOf(model));
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.rowClass), <RowClass>[
        RowClass.ahead,
        RowClass.base,
        RowClass.portability,
      ]);
    });
  });

  group('templates', () {
    test('a template puts the number of the range into the label and capability', () {
      final Model model = parseModel(ranged(
        factors: '''
      a:
        range: r
        values:
          a1: { label: "v{floor}", capabilities: { ver: "{floor}" } }
          a2: { label: "v{newest}", capabilities: { ver: "{newest}" } }''',
        rows: <String>[oneFactor('a1'), oneFactor('a2')],
      ));
      final Derived derived = deriveRows(model, lockOf(model));
      expect(derived.problems, isEmpty);
      expect(derived.rows.last.name, 'pkg: T v24.04 (here)');
      expect(derived.rows.last.capabilities, <String, String>{'ver': '24.04'});
      expect(derived.rows.first.capabilities, <String, String>{'ver': '20.04'});
    });

    test('no-number: a template for a number the range lacks skips the row', () {
      final Model model = parseModel(ranged(
        factors: '''
      a:
        range: s
        values:
          a1: {}
          a2: { label: "v{newest}" }''',
        rows: <String>[oneFactor('a2')],
      ));
      final Derived derived = deriveRows(model, lockOf(model));
      expect(derived.rows, isEmpty);
      expect(derived.problems.first.kind, 'no-number');
      expect(derived.problems.first.message,
          'row w/t/a2 on m1: the range "s" has no newest number');
    });

    test('no-number in the fast block: the check has no line', () {
      final Model model = parseModel(ranged(
        factors: '''
      a:
        range: s
        values:
          a1: { capabilities: { ver: "{newest}" } }''',
      ));
      final Generated generated = generateBlocks(model, const <RunRow>[], lockOf(model));
      expect(generated.problems.map((Problem p) => p.kind), <String>['no-number']);
      expect(generated.problems.single.message,
          't: the range "s" has no newest number');
      expect(generated.blocks['fast'], '');
    });

    group('a computed range with a floor in the model', () {
      const String latest = '''
ranges:
  l: { tracks: bcd/chrome, floor: "80", why: "the oldest build we run" }
''';
      const String factors = '''
      a:
        range: l
        values:
          a1: { label: "v{floor}", capabilities: { ver: "{floor}" } }''';

      test('has the model floor in the template of a row', () {
        final Model model = parseModel(
            '$latest${smallModel(factors: factors, rows: <String>[oneFactor('a1')])}');
        final Derived derived = deriveRows(model, lockOf(model));
        expect(derived.problems, isEmpty);
        expect(derived.rows.single.name, 'pkg: T (here)');
        expect(derived.rows.single.capabilities, <String, String>{'ver': '80'});
      });

      test('has the model floor in the fast block', () {
        final Model model = parseModel('$latest${smallModel(factors: factors)}');
        final Generated generated = generateBlocks(model, const <RunRow>[], lockOf(model));
        expect(generated.problems, isEmpty);
        expect(generated.blocks['fast'], contains('ver: "80"'));
      });

      test('has the lock floor first, when the lock has one', () {
        final Model model = parseModel(
            '''
ranges:
  l: { stated: "70 and newer", arch: x, source: "https://example.org" }
${smallModel(factors: factors, rows: <String>[oneFactor('a1')])}''');
        final Derived derived = deriveRows(model, lockOf(model));
        expect(derived.rows.single.capabilities, <String, String>{'ver': '70'});
      });
    });

    test('a range chosen by another factor uses the range of the cell', () {
      final Model model = parseModel(ranged(
        factors: '''
      b: { values: [b1, b2] }
      a:
        range: { by: b, of: { b1: r, b2: s } }
        values:
          a1: {}
          a2: { label: "v{floor}" }''',
        rows: <String>['{ cell: w/t/b2/a2, runner: m1, timeout: 5 }'],
      ));
      final Derived derived = deriveRows(model, lockOf(model));
      expect(derived.problems, isEmpty);
      expect(derived.rows.single.name, 'pkg: T b2, v15.6 (here) [pair-wise]');
    });
  });

  group('new FormatExceptions', () {
    test('an unknown range name, in a factor, in of, in claims and in versions', () {
      expectPath(
        ranged(factors: '      a: { range: nope, values: [a1] }'),
        'worlds.w.factors.a.range',
      );
      expectPath(
        ranged(factors: '''
      b: { values: [b1] }
      a: { range: { by: b, of: { b1: nope } }, values: [a1] }'''),
        'worlds.w.factors.a.range.of.b1',
      );
      expectPath(
        ranged(top: 'claims:\n  - { target: X, range: nope }\n'),
        'claims[0].range',
      );
      expectPath(
        ranged(runners: '  m1: { label: here, at: { where: here }, versions: { nope: "1" } }'),
        'runners.m1.versions.nope',
      );
    });

    test('range.by that names no factor, and of that is not the values of by', () {
      expectPath(
        ranged(factors: '      a: { range: { by: zz, of: { x: r } }, values: [a1] }'),
        'worlds.w.factors.a.range.by',
      );
      expectPath(
        ranged(factors: '''
      b: { values: [b1, b2] }
      a: { range: { by: b, of: { b1: r } }, values: [a1] }'''),
        'worlds.w.factors.a.range.of',
      );
      expectPath(
        ranged(factors: '''
      b: { values: [b1] }
      a: { range: { by: b, of: { b1: r, b9: r } }, values: [a1] }'''),
        'worlds.w.factors.a.range.of',
      );
      expectAccepted(ranged(factors: '''
      b: { values: [b1, b2] }
      a: { range: { by: b, of: { b1: r, b2: s } }, values: [a1] }'''));
    });

    test('a template in a factor without a range', () {
      expectPath(
        ranged(factors: '      a: { values: { a1: { label: "v{floor}" } } }'),
        'worlds.w.factors.a.values.a1.label',
      );
      expectPath(
        ranged(factors: '      a: { values: { a1: { capabilities: { k: "{newest}" } } } }'),
        'worlds.w.factors.a.values.a1.capabilities.k',
      );
      expectAccepted(ranged(
          factors: '      a: { range: r, values: { a1: { label: "v{floor}" } } }'));
    });

    test('a versions text that is not a dotted number', () {
      expectPath(
        ranged(runners: '  m1: { label: here, at: { where: here }, versions: { r: "26.x" } }'),
        'runners.m1.versions.r',
      );
      expectAccepted(ranged(
          runners: '  m1: { label: here, at: { where: here }, versions: { r: "26.04" } }'));
    });

    test('a range entry needs flutter, or all three stated parts', () {
      expectPath('ranges:\n  r: { stated: "1 to 2", arch: x }\n${smallModel()}',
          'ranges.r.source');
      expectPath('ranges:\n  r: { flutter: A, arch: x }\n${smallModel()}',
          'ranges.r.arch');
    });
  });

  group('unsafe text', () {
    test('names: one accepted, one refused, for each kind of name', () {
      const String bad = "'bad name'";
      expectPath(ranged(checks: "  $bad: { kind: pkg, label: T, timeout: 5 }"),
          'checks.bad name');
      expectPath(ranged(runners: "  $bad: { label: here, at: { where: here } }"),
          'runners.bad name');
      expectPath(ranged(factors: "      $bad: { values: [a1] }"),
          'worlds.w.factors.bad name');
      expectPath(ranged(factors: "      a: { values: [$bad] }"),
          'worlds.w.factors.a.values[0]');
      expectPath(ranged(factors: "      a: { arg: $bad, values: [a1] }"),
          'worlds.w.factors.a.arg');
      expectPath(
          ranged(
              checks:
                  "  t: { kind: pkg, label: T, world: w, timeout: 5, capabilities: { $bad: x } }"),
          'checks.t.capabilities.bad name');
      expectPath(ranged(top: "paths:\n  $bad: [lib]\n"), 'paths.bad name');
      expectPath('ranges:\n  $bad: { flutter: A }\n${smallModel()}', 'ranges.bad name');
      expectPath(
          smallModel()
              .replaceAll('worlds:\n  w:', 'worlds:\n  $bad:')
              .replaceAll('world: w,', 'world: $bad,'),
          'worlds.bad name');
      expectAccepted(
          ranged(runners: '  m1.2-b_c: { label: here, at: { where: here } }'));
    });

    for (final String bad in <String>[
      r'a\"b',
      r'a\\b',
      'a#b',
      r'a\x01b',
      'a{b',
      'a}b',
      'a{ceil}b',
    ]) {
      test('a label, kind and capability text may not hold $bad', () {
        expectPath(ranged(checks: '  t: { kind: pkg, label: "$bad", world: w, timeout: 5 }'),
            'checks.t.label');
        expectPath(ranged(checks: '  t: { kind: "$bad", label: T, world: w, timeout: 5 }'),
            'checks.t.kind');
        expectPath(
            ranged(
                checks:
                    '  t: { kind: pkg, label: T, world: w, timeout: 5, capabilities: { k: "$bad" } }'),
            'checks.t.capabilities.k');
        expectPath(ranged(factors: '      a: { range: r, values: { a1: { label: "$bad" } } }'),
            'worlds.w.factors.a.values.a1.label');
        expectPath(
            ranged(
                factors:
                    '      a: { range: r, values: { a1: { capabilities: { k: "$bad" } } } }'),
            'worlds.w.factors.a.values.a1.capabilities.k');
      });
    }

    test('a claim target, a stated phrase and its arch', () {
      expectPath(ranged(top: 'claims:\n  - { target: "a#b", range: r }\n'),
          'claims[0].target');
      expectPath(
          'ranges:\n  q: { stated: "a\\"b", arch: x, source: y }\n${smallModel()}',
          'ranges.q.stated');
      expectPath(
          'ranges:\n  q: { stated: "1 to 2", arch: "a{b", source: y }\n${smallModel()}',
          'ranges.q.arch');
      expectAccepted(ranged(top: 'claims:\n  - { target: "macOS, in an app", range: r }\n'));
    });

    test('a glob may not hold a quote or a control character', () {
      expectPath(ranged(top: "paths:\n  code: [\"it's\"]\n"), 'paths.code[0]');
      expectPath(ranged(top: 'paths:\n  code: ["a\\x01b"]\n'), 'paths.code[0]');
      expectAccepted(ranged(top: 'paths:\n  code: ["lib/**", "a b/*.dart"]\n'));
    });
  });

  group('readme block', () {
    test('every | inside a cell is escaped, and a claim names its range', () {
      final Model model = parseModel(ranged(
        top: 'claims:\n  - { target: "A | B", range: r }\n  - { target: C, range: s }\n',
      ));
      final Generated generated = generateBlocks(model, const <RunRow>[], lockOf(model));
      expect(generated.blocks['readme'], '''
| Target | Architectures | Supported versions |
|---|---|---|
| A \\| B | x64 | 20.04 to 24.04 |
| C | Arm64 | 15.6 and newer |
''');
    });
  });
}
