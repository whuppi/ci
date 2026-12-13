import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// A model whose worlds hold a runner factor, an argument and a free factor.
String rowsModel({
  String checks = '  t: { kind: pkg, label: T, world: w, timeout: 5 }',
  List<String> rows = const <String>[],
}) {
  return '''
runners:
  r1: { label: one, at: { where: here } }
  r2: { label: two, at: { where: there } }
  r3: { label: three, at: { where: here } }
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
          f2: { label: FS two, capabilities: { fat: yes } }
          f3: { label: k2 }
    never:
      - { at: { where: there, kind: k2 }, why: not there }
rows:${rows.isEmpty ? ' []' : '\n${rows.map((String r) => '  - $r').join('\n')}'}
''';
}

String spec(String cell, String runner) =>
    '{ cell: $cell, runner: $runner, timeout: 7 }';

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
      expect(firefox.timeout, 30);
      expect(firefox.rowClass, RowClass.base);
      expect(derived.problems.map((Problem p) => p.kind), isEmpty);
    });

    test('a row without a timeout takes its check\'s; one with a timeout wins', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        '{ cell: w/t/here/k1/f1, runner: r1 }',
        '{ cell: w/t/here/k2/f1, runner: r1, timeout: 9 }',
      ]));
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.timeout), <int>[5, 9]);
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

    test('a row two values from the base is pairWise', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        spec('w/t/here/k2/f2', 'r1'),
      ]));
      final RunRow row = derived.rows.single;
      expect(row.rowClass, RowClass.pairWise);
      expect(row.name, 'pkg: T k2, FS two (one) [pair-wise]');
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

    test('a stated class places the row in a rarer run than it computes to', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        '{ cell: w/t/here/k2/f1, runner: r1, class: pair-wise }',
        '{ cell: w/t/here/k1/f1, runner: r1, class: portability }',
      ]));
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.rowClass),
          <RowClass>[RowClass.pairWise, RowClass.portability]);
      expect(derived.rows.first.name, 'pkg: T k2 (one) [pair-wise]');
      expect(derived.rows.last.name, 'pkg: T (one) [portability]');
    });

    test('a stated class never places a row in a commoner run', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        '{ cell: w/t/here/k2/f2, runner: r1, class: base }',
        '{ cell: w/t/here/k2/f1, runner: r1 }',
        '{ cell: w/t/here/k2/f1, runner: r3, class: base }',
      ]));
      expect(derived.rows, hasLength(1));
      expect(kindsOf(derived), <String>['bad-row-class', 'bad-row-class']);
      expect(derived.problems.first.message,
          contains('"base" runs the row in every run "pair-wise" runs in and more'));
      // The third entry computes to portability, whose runs are a subset of base
      // ones: naming base would take the row out of no run at all.
      expect(derived.problems.last.message, contains('rows[2].class'));
      expect(derived.problems.last.message,
          contains('"base" runs the row in every run "portability" runs in and more'));
    });

    test('a stated class that is the computed one is refused', () {
      final Derived derived = derive(rowsModel(rows: <String>[
        '{ cell: w/t/here/k2/f1, runner: r1, class: base }',
      ]));
      expect(derived.rows, isEmpty);
      // The refused entry is the check's only row, so `check-not-run` speaks too.
      expect(kindsOf(derived), contains('bad-row-class'));
      expect(derived.problems.first.message,
          contains('"base" is the class the row computes to; take the key out'));
    });

    test('a stated class is one of the four words', () {
      expect(
          () => parseModel(rowsModel(rows: <String>[
                '{ cell: w/t/here/k2/f1, runner: r1, class: frequent }',
              ])),
          throwsFormatException);
    });

    test('capabilities of the check come before those of the values', () {
      final Derived derived = derive(rowsModel(
        checks:
            '  t: { kind: pkg, label: T, world: w, timeout: 5, capabilities: { chrome: true } }',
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
  t: { kind: pkg, label: T, world: w, timeout: 5 }
  v: { kind: pkg, label: V, world: w, timeout: 5, at: { kind: k1 } }''',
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
            '  t: { kind: pkg, label: T, world: w, timeout: 5, capabilities: { fat: no } }',
        rows: <String>[spec('w/t/here/k1/f2', 'r1')],
      ));
      expect(kindsOf(derived), contains('capability-conflict'));
      expect(derived.problems.first.message, contains('fat'));
    });

    test('check-not-run names a world check with no row, not a local one', () {
      final Derived derived = derive(rowsModel(
        checks: '''
  t: { kind: pkg, label: T, world: w, timeout: 5 }
  lint: { kind: static, label: Lint, timeout: 5 }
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
