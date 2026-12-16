import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// A model whose worlds hold a runner factor, an argument and a free factor.
String rowsModel({
  String checks = '  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }',
  List<String> rows = const <String>[],
  String verdicts = '',
}) {
  return '''
runners:
  r1: { title: one, at: { where: here } }
  r2: { title: two, at: { where: there } }
  r3: { title: three, at: { where: here } }
checks:
$checks
worlds:
  w:
    factors:
      check: { from: check }
      where: { from: runner, values: [here, there] }
      kind: { arg: KIND, values: [k1, k2] }
      fs:
        values:
          f1: {}
          f2: { title: FS two, capabilities: { fat: yes } }
          f3: { title: k2 }
    never:
      - { at: { where: there, kind: k2 }, why: not there }
$verdicts
rows:${rows.isEmpty ? ' []' : '\n${rows.map((String r) => '  - $r').join('\n')}'}
''';
}

String spec(String cell, String runner) =>
    '{ cell: $cell, runner: $runner, timeout_minutes: 7 }';

Derived derive(String yaml) => deriveRows(parseModel(yaml));

List<String> kindsOf(Derived derived) =>
    derived.problems.map((Problem p) => p.kind).toList();

void main() {
  group('deriveRows', () {
    test('the fixture rows: names, arguments and capabilities', () {
      final Derived derived = deriveRows(fixtureModel(), fixtureLock());
      expect(derived.rows, hasLength(16));
      final RunRow firefox = derived.rows
          .firstWhere((RunRow r) => r.name == 'pkg: Web Firefox (ubuntu-x64)');
      expect(firefox.runner, 'ubuntu-24.04');
      expect(firefox.check, 'test-web');
      expect(firefox.args, <String>['BROWSER=firefox']);
      expect(firefox.capabilities, <String, String>{'firefox': 'true'});
      expect(firefox.timeoutMinutes, 30);
      expect(firefox.rowClass, RowClass.base);
      expect(derived.problems.map((Problem p) => p.kind), isEmpty);
    });

    test('a row without a timeout_minutes takes its check\'s; one with a timeout_minutes wins', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        '{ cell: w/t/here/k1/f1, runner: r1 }',
        '{ cell: w/t/here/k2/f1, runner: r1, timeout_minutes: 9 }',
      ]));
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.timeoutMinutes), <int>[5, 9]);
    });

    test('a row one value from the base is base, with its title and args', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        spec('w/t/here/k2/f1', 'r1'),
      ]));
      expect(derived.problems, isEmpty);
      final RunRow row = derived.rows.single;
      expect(row.rowClass, RowClass.base);
      expect(row.name, 'pkg: T k2 (one)');
      expect(row.args, <String>['KIND=k2']);
      expect(row.capabilities, isEmpty);
      expect(row.cells, <String>['w/t/here/k2/f1']);
    });

    test('a row two values from the base is pairwise', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        spec('w/t/here/k2/f2', 'r1'),
      ]));
      final RunRow row = derived.rows.single;
      expect(row.rowClass, RowClass.pairwise);
      expect(row.name, 'pkg: T k2, FS two (one) [pairwise]');
      expect(row.capabilities, <String, String>{'fat': 'yes'});
    });

    test('a value named in bases does not count as away', () {
      final String model = rowsModel(rows: <String>[
        spec('w/t/here/k2/f2', 'r1'),
      ]).replaceFirst('kind: { arg: KIND, values: [k1, k2] }',
          'kind: { arg: KIND, values: [k1, k2], bases: [k1, k2] }');
      final RunRow row = derive(model).rows.single;
      expect(row.rowClass, RowClass.base);
      expect(row.name, 'pkg: T k2, FS two (one)');
      expect(row.args, <String>['KIND=k2']);
    });

    test('bases must be values, hold the first, and belong to a free factor', () {
      for (final String bad in <String>[
        'kind: { arg: KIND, values: [k1, k2], bases: [k3] }',
        'kind: { arg: KIND, values: [k1, k2], bases: [k2] }',
        'kind: { arg: KIND, values: [k1, k2], bases: [k1, k1] }',
      ]) {
        expect(
            () => parseModel(rowsModel()
                .replaceFirst('kind: { arg: KIND, values: [k1, k2] }', bad)),
            throwsFormatException);
      }
      expect(
          () => parseModel(rowsModel().replaceFirst(
              'where: { from: runner, values: [here, there] }',
              'where: { from: runner, values: [here, there], bases: [here] }')),
          throwsFormatException);
    });

    test('the same values on a second runner is portability', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        spec('w/t/here/k2/f1', 'r1'),
        spec('w/t/here/k2/f1', 'r3'),
      ]));
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.rowClass),
          <RowClass>[RowClass.base, RowClass.portability]);
      expect(derived.rows.last.name, 'pkg: T k2 (three) [portability]');
    });

    test('reordering rows changes no class: the runner first in runners holds the base', () {
      final String forward = rowsModel(rows: <String>[
        spec('w/t/here/k2/f1', 'r1'),
        spec('w/t/here/k2/f1', 'r3'),
      ]);
      final String reversed = rowsModel(rows: <String>[
        spec('w/t/here/k2/f1', 'r3'),
        spec('w/t/here/k2/f1', 'r1'),
      ]);
      Map<String, RowClass> classes(Derived derived) =>
          <String, RowClass>{for (final RunRow r in derived.rows) r.runner: r.rowClass};
      expect(classes(derive(reversed)), classes(derive(forward)));
      expect(classes(derive(reversed)),
          <String, RowClass>{'r1': RowClass.base, 'r3': RowClass.portability});
    });

    test('a row entry takes no class: the key is refused, naming the replacement', () {
      expect(
          () => parseModel(rowsModel(rows: <String>[
                '{ cell: w/t/here/k2/f1, runner: r1, class: pairwise }',
              ])),
          throwsA(isA<FormatException>().having(
              (FormatException e) => e.message,
              'message',
              contains('a row entry takes no class'))));
    });

    test('a row on an argued cell with by is sample, even on another runner', () {
      final Derived derived = derive(rowsModel(
        verdicts:
            '    verdicts:\n      - { at: { where: here, kind: k2, fs: f1 }, verdict: argued, why: "the row tests it", rests_on: { kind: k1 } }',
        rows: <String>[
          spec('w/t/here/k2/f1', 'r1'),
          spec('w/t/here/k2/f1', 'r3'),
        ],
      ));
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.rowClass),
          <RowClass>[RowClass.sample, RowClass.sample]);
      expect(derived.rows.first.name, 'pkg: T k2 (one) [sample]');
      expect(derived.rows.last.name, 'pkg: T k2 (three) [sample]');
    });

    test('capabilities of the check come before those of the values', () {
      final Derived derived = derive(rowsModel(
        checks:
            '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, capabilities: { chrome: true } }',
        rows: <String>[spec('w/t/here/k1/f2', 'r1')],
      ));
      expect(derived.rows.single.capabilities.entries.map((e) => e.key),
          <String>['chrome', 'fat']);
    });
  });

  group('deriveRows problems', () {
    test('unknown-runner', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        spec('w/t/here/k1/f1', 'ghost'),
      ]));
      expect(kindsOf(derived), contains('unknown-runner'));
      expect(derived.problems.first.message,
          allOf(contains('w/t/here/k1/f1'), contains('ghost')));
      expect(derived.rows, isEmpty);
    });

    test('no-such-cell for a never, with its why', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        spec('w/t/there/k2/f1', 'r2'),
      ]));
      final Problem problem =
          derived.problems.firstWhere((Problem p) => p.kind == 'no-such-cell');
      expect(problem.message, endsWith('not there'));
      expect(problem.message, contains('r2'));
      expect(derived.rows, isEmpty);
    });

    test('no-such-cell for a check\'s at, with its why', () {
      final Derived derived = derive(rowsModel(
        checks: '''
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
  v: { group: pkg, title: V, world: w, timeout_minutes: 5, at: { kind: k1 } }''',
        rows: <String>[
          spec('w/t/here/k1/f1', 'r1'),
          spec('w/v/here/k2/f1', 'r1'),
        ],
      ));
      final Problem problem =
          derived.problems.firstWhere((Problem p) => p.kind == 'no-such-cell');
      expect(problem.message, endsWith('v runs only at kind=k1'));
    });

    test('no-such-cell for an id that is no cell', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        spec('w/t/here', 'r1'),
        spec('nowhere/x', 'r1'),
      ]));
      expect(kindsOf(derived).where((String k) => k == 'no-such-cell'), hasLength(2));
    });

    test('runner-mismatch', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        spec('w/t/there/k1/f1', 'r1'),
      ]));
      expect(kindsOf(derived), contains('runner-mismatch'));
      expect(derived.rows, isEmpty);
    });

    test('duplicate-row', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        spec('w/t/here/k1/f1', 'r1'),
        spec('w/t/here/k1/f1', 'r1'),
      ]));
      expect(kindsOf(derived), contains('duplicate-row'));
      expect(derived.rows, hasLength(1));
    });

    test('duplicate-row-name', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        spec('w/t/here/k2/f1', 'r1'),
        spec('w/t/here/k1/f3', 'r1'),
      ]));
      expect(kindsOf(derived), contains('duplicate-row-name'));
      expect(derived.problems.first.message, contains('pkg: T k2 (one)'));
    });

    test('capability-conflict', () {
      final Derived derived = derive(rowsModel(
        checks:
            '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, capabilities: { fat: no } }',
        rows: <String>[spec('w/t/here/k1/f2', 'r1')],
      ));
      expect(kindsOf(derived), contains('capability-conflict'));
      expect(derived.problems.first.message, contains('fat'));
    });

    test('check-not-run names a world check with no row, not a local one', () {
      final Derived derived = derive(rowsModel(
        checks: '''
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
  lint: { group: static, title: Lint, timeout_minutes: 5 }
  phone: { local: needs a phone }''',
        rows: <String>[spec('w/t/here/k1/f1', 'r1')],
      ));
      expect(derived.problems, isEmpty);
      final Derived none = derive(rowsModel());
      expect(none.problems.map((Problem p) => '${p.kind} ${p.message}'),
          <String>['check-not-run t has no row']);
    });
  });
}
