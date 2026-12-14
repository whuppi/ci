import 'package:test/test.dart';

import 'package:support_matrix/src/generate.dart';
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

  group('a check with inner_limit adds one expiry of its bound, times slow', () {
    test('a runner at slow 6 and inner_limit 120 adds 12 minutes', () {
      final RunRow row = deriveRows(parseModel(slowModel(runner: ', slow: 6'))).rows.single;
      expect(row.timeout, 17);
      expect(row.args, <String>['SLOW=6']);
    });

    test('a factor value at slow 2 multiplies into the runner\'s 6', () {
      final Derived derived = deriveRows(parseModel(
          slowModel(runner: ', slow: 6', fs: ' slow: 2 ')));
      expect(derived.problems, isEmpty);
      expect(derived.rows.single.timeout, 29);
      expect(derived.rows.single.args, <String>['SLOW=12']);
    });

    test('a row\'s stated timeout takes the same sum', () {
      final Derived derived = deriveRows(parseModel(slowModel(
          runner: ', slow: 6',
          row: '{ cell: w/t/here/k1/f1, runner: r1, timeout: 7 }')));
      expect(derived.rows.single.timeout, 19);
    });

    test('a runner with no slow is no-slow, and its row runs at 1', () {
      final Derived derived = deriveRows(parseModel(slowModel()));
      expect(derived.problems.map((Problem p) => p.kind), <String>['no-slow']);
      expect(derived.problems.single.message, contains('r1'));
      expect(derived.rows.single.timeout, 7);
      expect(derived.rows.single.args, <String>['SLOW=1']);
    });

    test('a check with no inner_limit keeps its timeout and passes no SLOW', () {
      final Derived derived = deriveRows(parseModel(slowModel(
          runner: ', slow: 6',
          check: 't: { kind: pkg, label: T, world: w, timeout: 5 }')));
      expect(derived.problems, isEmpty);
      expect(derived.rows.single.timeout, 5);
      expect(derived.rows.single.args, isEmpty);
    });

    test('hung names the target on the row, and a check without one has none', () {
      expect(
        deriveRows(parseModel(slowModel(
                runner: ', slow: 6',
                check: 't: { kind: pkg, label: T, world: w, timeout: 5, inner_limit: 120, hung: test-hung }')))
            .rows
            .single
            .hung,
        'test-hung',
      );
      expect(
        deriveRows(parseModel(slowModel(runner: ', slow: 6'))).rows.single.hung,
        isNull,
      );
    });

    test('the generated row carries hung', () {
      final Model model = parseModel(slowModel(
          runner: ', slow: 6',
          check: 't: { kind: pkg, label: T, world: w, timeout: 5, inner_limit: 120, hung: test-hung }'));
      final Generated generated = generateBlocks(model, deriveRows(model).rows);
      expect(generated.blocks['matrix-base'].toString(), contains('hung: test-hung'));
    });

    test('a row whose sum is over the ceiling is timeout-over-ceiling', () {
      final Derived derived = deriveRows(parseModel(slowModel(
          runner: ', slow: 6, ceiling: 100',
          check: 't: { kind: pkg, label: T, world: w, timeout: 90, inner_limit: 120 }')));
      expect(derived.problems.map((Problem p) => p.kind),
          <String>['timeout-over-ceiling']);
      expect(derived.problems.single.message, contains('102 minutes'));
    });

    test('slow must be a whole number above 0, on a runner and on a value', () {
      expect(() => parseModel(slowModel(runner: ', slow: 0')), throwsFormatException);
      expect(() => parseModel(slowModel(runner: ', slow: 1.5')), throwsFormatException);
      expect(() => parseModel(slowModel(fs: ' slow: 0 ')), throwsFormatException);
    });

    test('inner_limit is a whole number of seconds above 0', () {
      expect(
        () => parseModel(slowModel(
            check: 't: { kind: pkg, label: T, world: w, timeout: 5, inner_limit: 0 }')),
        throwsFormatException,
      );
    });

    test('hung without inner_limit is refused', () {
      expect(
        () => parseModel(slowModel(
            check: 't: { kind: pkg, label: T, world: w, timeout: 5, hung: test-hung }')),
        throwsFormatException,
      );
    });
  });
}

/// One check `t` of one base row on runner `r1`, with the runner's extra keys
/// [runner], the value `f1`'s keys [fs], the check's line [check] and the row
/// line [row].
String slowModel({
  String runner = '',
  String fs = '',
  String check = 't: { kind: pkg, label: T, world: w, timeout: 5, inner_limit: 120 }',
  String row = '{ cell: w/t/here/k1/f1, runner: r1 }',
}) =>
    '''
runners:
  r1: { label: one, at: { where: here }$runner }
checks:
  $check
worlds:
  w:
    factors:
      check: { from: check }
      where: { from: runner, values: [here] }
      kind: { arg: KIND, values: [k1] }
      fs:
        values:
          f1: {$fs}
rows:
  - $row
''';
