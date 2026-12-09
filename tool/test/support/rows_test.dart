import 'package:test/test.dart';

import '../../support/src/model.dart';
import '../../support/src/rows.dart';
import '../../support/src/types.dart';
import 'helpers.dart';

Placement place(String model, List<String> rows) {
  final Model parsed = parseModel(model);
  return placeRows(parsed, parsed.worlds.single, parseRows(smallWorkflow(rows)));
}

const String machineModel = '''
roadmap: road.md
machines:
  r1: { where: here, other: x }
  r2: { where: nowhere }
worlds:
  w:
    runs: [t]
    factors:
      where: { values: [here, there], from: machine }
      kind:  { values: [k1, k2], from: "arg KIND" }
      fs:    { values: [f1, f2], from: "row fs" }
    never:
      - { at: { where: there, kind: k2 }, why: not there }
''';

void main() {
  group('parseRows', () {
    test('reads the fixture rows with args and keys', () {
      final List<Row> rows = fixtureRows();
      expect(rows, hasLength(11));
      final Row firefox =
          rows.firstWhere((Row r) => r.name == 'pkg: Web Firefox (ubuntu-x64)');
      expect(firefox.runner, 'ubuntu-24.04');
      expect(firefox.make, 'test-web');
      expect(firefox.args, <String, String>{'BROWSER': 'firefox'});
      expect(firefox.keys['firefox'], 'true');
      expect(firefox.keys['timeout'], '30');
    });

    test('a job without a matrix list contributes nothing', () {
      expect(parseRows('jobs:\n  a:\n    steps: []\n'), isEmpty);
      expect(parseRows('name: x\n'), isEmpty);
    });

    test('an entry without name, runner and make is skipped', () {
      final List<Row> rows = parseRows(smallWorkflow(<String>[
        '{ name: a, runner: r1 }',
        '{ name: b, runner: r1, make: t }',
      ]));
      expect(rows.map((Row r) => r.name), <String>['b']);
    });

    test('an args pair without = is refused', () {
      expect(
        () => parseRows(smallWorkflow(<String>[
          '{ name: a, runner: r1, make: t, args: "KIND=k1 oops" }',
        ])),
        throwsA(isA<FormatException>().having(
            (FormatException e) => e.message, 'message', startsWith('jobs.j'))),
      );
    });
  });

  group('placeRows', () {
    test('the fixture rows land on the oracle cells', () {
      final Model model = fixtureModel();
      final List<Row> rows = fixtureRows();
      final Placement web = placeRows(model, fixtureWorld('web'), rows);
      expect(web.problems, isEmpty);
      expect(web.rowsByCellId, <String, List<String>>{
        'web/chrome/linux/newest/normal/js/window': <String>['pkg: Web (ubuntu-x64)'],
        'web/chrome/macos/newest/normal/js/window': <String>['pkg: Web (macos-arm64) [P]'],
        'web/chrome/windows/newest/normal/js/window': <String>['pkg: Web (win-x64) [P]'],
        'web/firefox/linux/newest/normal/js/window': <String>['pkg: Web Firefox (ubuntu-x64)'],
        'web/firefox/macos/newest/normal/js/window': <String>['pkg: Web Firefox (macos-arm64) [P]'],
        'web/firefox/windows/newest/normal/js/window': <String>['pkg: Web Firefox (win-x64) [P]'],
        'web/safari/macos/newest/normal/js/window': <String>['pkg: Web Safari (macos-arm64)'],
      });
      final Placement native = placeRows(model, fixtureWorld('native'), rows);
      expect(native.problems, isEmpty);
      expect(native.rowsByCellId, <String, List<String>>{
        'native/linux/x64/default/pinned': <String>['pkg: Linux (ubuntu-x64)'],
        'native/macos/arm64/default/pinned': <String>['pkg: macOS (macos-arm64)'],
        'native/windows/x64/default/pinned': <String>['pkg: Windows (win-x64)'],
      });
    });

    test('the row of another target is placed nowhere and is no problem', () {
      final Placement placement = placeRows(
          fixtureModel(), fixtureWorld('web'), fixtureRows());
      expect(
        placement.rowsByCellId.values.expand((List<String> n) => n),
        isNot(contains('int: CLI example (ubuntu-x64)')),
      );
      expect(placement.problems, isEmpty);
    });

    test('args and row keys fill factors, and the base value is the default', () {
      final Placement placement = place(machineModel, <String>[
        '{ name: n1, runner: r1, make: t, args: "KIND=k2", fs: f2 }',
        '{ name: n2, runner: r1, make: t }',
      ]);
      expect(placement.problems, isEmpty);
      expect(placement.rowsByCellId, <String, List<String>>{
        'w/here/k2/f2': <String>['n1'],
        'w/here/k1/f1': <String>['n2'],
      });
    });

    test('two rows on one cell keep file order', () {
      final Placement placement = place(machineModel, <String>[
        '{ name: n1, runner: r1, make: t }',
        '{ name: n2, runner: r1, make: t }',
      ]);
      expect(placement.rowsByCellId['w/here/k1/f1'], <String>['n1', 'n2']);
    });

    test('unknown-runner', () {
      final Placement placement = place(machineModel, <String>[
        '{ name: n1, runner: ghost, make: t }',
      ]);
      expect(placement.problems.single.kind, 'unknown-runner');
      expect(placement.problems.single.message, contains('n1'));
      expect(placement.rowsByCellId, isEmpty);
    });

    test('machine-lacks-factor', () {
      final Model model = parseModel(machineModel.replaceFirst(
          'r2: { where: nowhere }', 'r2: { other: nowhere }'));
      final Placement placement = placeRows(
        model,
        model.worlds.single,
        parseRows(smallWorkflow(<String>['{ name: n1, runner: r2, make: t }'])),
      );
      expect(placement.problems.single.kind, 'machine-lacks-factor');
      expect(placement.problems.single.message, contains('n1'));
    });

    test('bad-value', () {
      final Placement placement = place(machineModel, <String>[
        '{ name: n1, runner: r1, make: t, args: "KIND=k9" }',
        '{ name: n2, runner: r2, make: t }',
      ]);
      expect(placement.problems.map((Problem p) => p.kind),
          <String>['bad-value', 'bad-value']);
      expect(placement.rowsByCellId, isEmpty);
    });

    test('row-on-never', () {
      final Model model = parseModel(machineModel.replaceFirst(
          'r2: { where: nowhere }', 'r2: { where: there }'));
      final Placement placement = placeRows(
        model,
        model.worlds.single,
        parseRows(smallWorkflow(<String>[
          '{ name: n1, runner: r2, make: t, args: "KIND=k2" }',
        ])),
      );
      expect(placement.problems.single.kind, 'row-on-never');
      expect(placement.problems.single.message, contains('n1'));
      expect(placement.rowsByCellId, isEmpty);
    });
  });
}
