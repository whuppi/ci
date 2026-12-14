import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/script_limits.dart';
import 'package:support_matrix/src/tables.dart';
import 'package:support_matrix/src/types.dart';

/// A script whose block declares two limits, one per line.
const String scriptText = r'''
#!/usr/bin/env bash
: "${VERSION:=1500}"   # one version
: "${REMOVAL:=300}"   # one removal
VERSION_LIMIT="${VERSION:-1500}"
''';

/// A table of [count] values, all in the walk `15`.
String walkTable(int count) => '# columns: level walk\n'
    '${<String>[for (int i = 0; i < count; i++) '15.$i\t15\n'].join()}';

/// A model whose world `w` has a walking factor `level` over `levels.txt`,
/// its `walk_limits` [limits] (empty for none), the check's [timeout], the
/// runner's [ceiling] (empty for none) and one `*` row on the scarce runner.
String walkModel({
  String limits = '',
  String timeout = '20',
  String ceiling = '',
}) =>
    '''
runners:
  m1: { label: mac, at: { where: linux }, scarce: "one machine at a time"$ceiling }
checks:
  t: { kind: capability, label: Phone, world: w, timeout: $timeout }
worlds:
  w:
    view: [where]
    factors:
      check: { from: check }
      where: { from: runner, values: [linux] }
      level:
        arg: LEVELS
        values_from:
          file: levels.txt
          value: level
          walk_by: walk
          walk_label: "Runtimes {walk}"$limits
rows:
  - { cell: w/t/linux/*, runner: m1 }
''';

const String threeValues = '''
# columns: level walk
15.2	15
15.4	15
15.6	15
''';

const String declaredLimits =
    '\n          walk_limits: { file: boot.sh, each: [VERSION, REMOVAL] }';

Expanded expanded(String yaml, {String table = threeValues}) =>
    expandTables(parseModel(yaml), readFile: (String path) {
      return path == 'levels.txt' ? table : scriptText;
    });

void main() {
  group('a script declares its limits in one block line each', () {
    test('scriptLimit reads the seconds a block line declares', () {
      expect(scriptLimit(scriptText, 'VERSION'), 1500);
      expect(scriptLimit(scriptText, 'REMOVAL'), 300);
    });

    test('a name without a block line is null, plain assignments included', () {
      expect(scriptLimit(scriptText, 'NOPE'), isNull);
      expect(scriptLimit(scriptText, 'VERSION_LIMIT'), isNull);
    });

    test('the block pattern refuses a line with no reason', () {
      expect(limitLinePattern.hasMatch(r': "${VERSION:=1500}"   # one version'),
          isTrue);
      expect(limitLinePattern.hasMatch(r': "${VERSION:=1500}"'), isFalse);
    });
  });

  group('a walk row takes its check\'s minutes plus its values\' limits', () {
    test('three values at 1500 and 300 seconds take 20 + 90 minutes', () {
      final Derived derived = deriveRows(expanded(walkModel(limits: declaredLimits)).model);
      expect(derived.problems, isEmpty);
      expect(derived.rows.single.timeout, 110);
    });

    test('thirteen values take 410 minutes and name the row over 360', () {
      final Derived derived = deriveRows(expanded(
        walkModel(limits: declaredLimits),
        table: walkTable(13),
      ).model);
      expect(derived.rows.single.timeout, 410);
      expect(derived.problems.map((Problem p) => p.kind),
          <String>['timeout-over-ceiling']);
      expect(derived.problems.single.message, contains('on m1'));
      expect(derived.problems.single.message, contains('410 minutes'));
    });

    test('a runner\'s ceiling key replaces the hosted 360', () {
      final Derived tight = deriveRows(expanded(
              walkModel(limits: declaredLimits, ceiling: ', ceiling: 100'))
          .model);
      expect(tight.problems.map((Problem p) => p.kind),
          <String>['timeout-over-ceiling']);
      final Derived roomy = deriveRows(expanded(
              walkModel(limits: declaredLimits, ceiling: ', ceiling: 120'))
          .model);
      expect(roomy.problems, isEmpty);
      expect(roomy.rows.single.timeout, 110);
    });

    test('a walk with no walk_limits is walk-no-limits and takes the check\'s minutes', () {
      final Expanded read = expanded(walkModel());
      expect(read.problems.map((Problem p) => p.kind),
          contains('walk-no-limits'));
      expect(deriveRows(read.model).rows.single.timeout, 20);
    });

    test('a limit the script does not declare is walk-no-limits, named', () {
      final Expanded read = expanded(walkModel(
        limits: '\n          walk_limits: { file: boot.sh, each: [VERSION, GONE] }',
      ));
      final Problem problem =
          read.problems.singleWhere((Problem p) => p.kind == 'walk-no-limits');
      expect(problem.message, contains('GONE'));
      expect(deriveRows(read.model).rows.single.timeout, 20);
    });
  });

  group('walk_limits and ceiling are checked at parse', () {
    test('walk_limits on a factor that does not walk is refused', () {
      expect(
        () => parseModel('''
runners:
  m1: { label: mac, at: { where: linux } }
checks:
  t: { kind: capability, label: Phone, world: w, timeout: 5 }
worlds:
  w:
    view: [where]
    factors:
      check: { from: check }
      where: { from: runner, values: [linux] }
      level:
        arg: LEVELS
        values_from:
          file: levels.txt
          value: level
          walk_limits: { file: boot.sh, each: [VERSION] }
rows: []
'''),
        throwsFormatException,
      );
    });

    test('walk_limits names a file and at least one limit', () {
      expect(
        () => parseModel(walkModel(
            limits: '\n          walk_limits: { file: boot.sh, each: [] }')),
        throwsFormatException,
      );
    });

    test('a ceiling below one minute is refused', () {
      expect(() => parseModel(walkModel(ceiling: ', ceiling: 0')),
          throwsFormatException);
    });
  });
}
