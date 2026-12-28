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
/// its `walk_limits` [limits] (empty for none), the check's [timeout_minutes], the
/// runner's [ceiling] (empty for none) and one `*` row on the scarce runner.
String walkModel({
  String limits = '',
  String timeoutMinutes = '20',
  String ceiling = '',
}) =>
    '''
runners:
  m1: { title: mac, at: { where: linux }, scarce: "one machine at a time"$ceiling }
checks:
  t: { group: capability, title: Phone, world: w, timeout_minutes: $timeoutMinutes }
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
          title: "Level {level}"
          walk_by: walk
          walk_title: "Runtimes {walk}"$limits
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
    // A value's limits are 1500 + 300 seconds, 30 minutes. The table's first and
    // last value are one-value rows, 20 + 30 minutes each; the values between
    // them are one walk row, 20 + 30 minutes for each of them.
    test('three values: the ends are one-value rows and the middle one is a walk, each 20 + 30 minutes', () {
      final Derived derived = deriveRows(expanded(walkModel(limits: declaredLimits)).model);
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.timeoutMinutes), <int>[50, 50, 50]);
      expect(derived.rows.map((RunRow r) => r.walked), <bool>[false, false, true]);
    });

    test('fourteen values: the walk of twelve between the ends takes 380 minutes, so its job of 384 is over 360', () {
      final Derived derived = deriveRows(expanded(
        walkModel(limits: declaredLimits),
        table: walkTable(14),
      ).model);
      expect(derived.rows.map((RunRow r) => r.timeoutMinutes), <int>[50, 50, 380]);
      expect(derived.problems.map((Problem p) => p.kind),
          <String>['timeout-over-ceiling']);
      expect(derived.problems.single.message, contains('on m1'));
      expect(derived.problems.single.message, contains('384 minutes'));
    });

    test('a runner\'s ceiling key replaces the hosted 360', () {
      final Derived tight = deriveRows(expanded(
              walkModel(limits: declaredLimits, ceiling: ', ceiling: 100'),
              table: walkTable(14))
          .model);
      expect(tight.problems.map((Problem p) => p.kind),
          <String>['timeout-over-ceiling']);
      final Derived roomy = deriveRows(expanded(
              walkModel(limits: declaredLimits, ceiling: ', ceiling: 400'),
              table: walkTable(14))
          .model);
      expect(roomy.problems, isEmpty);
      expect(roomy.rows.map((RunRow r) => r.timeoutMinutes), <int>[50, 50, 380]);
    });

    test('a walk with no walk_limits is walk-no-limits and takes the check\'s minutes', () {
      final Expanded read = expanded(walkModel());
      expect(read.problems.map((Problem p) => p.kind),
          contains('walk-no-limits'));
      expect(deriveRows(read.model).rows.map((RunRow r) => r.timeoutMinutes),
          <int>[20, 20, 20]);
    });

    test('a limit the script does not declare is walk-no-limits, named', () {
      final Expanded read = expanded(walkModel(
        limits: '\n          walk_limits: { file: boot.sh, each: [VERSION, GONE] }',
      ));
      final Problem problem =
          read.problems.singleWhere((Problem p) => p.kind == 'walk-no-limits');
      expect(problem.message, contains('GONE'));
      expect(deriveRows(read.model).rows.map((RunRow r) => r.timeoutMinutes),
          <int>[20, 20, 20]);
    });
  });

  group('walk_limits and ceiling are checked at parse', () {
    test('walk_limits on a factor that does not walk is refused', () {
      expect(
        () => parseModel('''
runners:
  m1: { title: mac, at: { where: linux } }
checks:
  t: { group: capability, title: Phone, world: w, timeout_minutes: 5 }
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

  group('a check with inner_limit_seconds adds one expiry of its bound, times slowdown', () {
    test('a runner at slowdown 6 and inner_limit_seconds 120 adds 12 minutes', () {
      final RunRow row = deriveRows(parseModel(slowModel(runner: ', slowdown: 6'))).rows.single;
      expect(row.timeoutMinutes, 17);
      expect(row.args, <String>['SLOWDOWN=6']);
    });

    test('a factor value at slowdown 2 multiplies into the runner\'s 6', () {
      final Derived derived = deriveRows(parseModel(
          slowModel(runner: ', slowdown: 6', fs: ' slowdown: 2 ')));
      expect(derived.problems, isEmpty);
      expect(derived.rows.single.timeoutMinutes, 29);
      expect(derived.rows.single.args, <String>['SLOWDOWN=12']);
    });

    test('a slowdown on Chrome\'s floor version leaves Chrome newest alone', () {
      final Derived derived = deriveRows(parseModel('''
runners:
  r1: { title: one, at: { where: here }, slowdown: 6 }
checks:
  t: { group: pkg, title: T, world: w, timeout_minutes: 5, inner_limit_seconds: 120 }
worlds:
  w:
    factors:
      check: { from: check }
      where: { from: runner, values: [here] }
      browser: { arg: BROWSER, values: [chrome, firefox] }
      version: { arg: VERSION, values: [newest, floor] }
    slowdowns:
      - { at: { browser: chrome, version: floor }, slowdown: 4 }
rows:
  - { cell: w/t/here/chrome/newest, runner: r1 }
  - { cell: w/t/here/chrome/floor, runner: r1 }
'''));
      expect(derived.problems, isEmpty);
      expect(derived.rows[0].args, contains('SLOWDOWN=6'));
      expect(derived.rows[0].timeoutMinutes, 17);
      expect(derived.rows[1].args, contains('SLOWDOWN=24'));
      expect(derived.rows[1].timeoutMinutes, 53);
    });

    test('a row\'s stated timeout_minutes takes the same sum', () {
      final Derived derived = deriveRows(parseModel(slowModel(
          runner: ', slowdown: 6',
          row: '{ cell: w/t/here/k1/f1, runner: r1, timeout_minutes: 7 }')));
      expect(derived.rows.single.timeoutMinutes, 19);
    });

    test('a runner with no slowdown is no-slowdown, and its row runs at 1', () {
      final Derived derived = deriveRows(parseModel(slowModel()));
      expect(derived.problems.map((Problem p) => p.kind), <String>['no-slowdown']);
      expect(derived.problems.single.message, contains('r1'));
      expect(derived.rows.single.timeoutMinutes, 7);
      expect(derived.rows.single.args, <String>['SLOWDOWN=1']);
    });

    test('a check with no inner_limit_seconds keeps its timeout_minutes and passes no SLOWDOWN', () {
      final Derived derived = deriveRows(parseModel(slowModel(
          runner: ', slowdown: 6',
          check: 't: { group: pkg, title: T, world: w, timeout_minutes: 5 }')));
      expect(derived.problems, isEmpty);
      expect(derived.rows.single.timeoutMinutes, 5);
      expect(derived.rows.single.args, isEmpty);
    });

    test('hung names the target on the row, and a check without one has none', () {
      expect(
        deriveRows(parseModel(slowModel(
                runner: ', slowdown: 6',
                check: 't: { group: pkg, title: T, world: w, timeout_minutes: 5, inner_limit_seconds: 120, hung: test-hung }')))
            .rows
            .single
            .hung,
        'test-hung',
      );
      expect(
        deriveRows(parseModel(slowModel(runner: ', slowdown: 6'))).rows.single.hung,
        isNull,
      );
    });

    test('the generated row carries hung', () {
      final Model model = parseModel(slowModel(
          runner: ', slowdown: 6',
          check: 't: { group: pkg, title: T, world: w, timeout_minutes: 5, inner_limit_seconds: 120, hung: test-hung }'));
      final Generated generated = generateBlocks(model, deriveRows(model).rows);
      expect(generated.blocks['rows'].toString(), contains('hung: test-hung'));
    });

    test('a row whose sum is over the ceiling is timeout-over-ceiling', () {
      final Derived derived = deriveRows(parseModel(slowModel(
          runner: ', slowdown: 6, ceiling: 100',
          check: 't: { group: pkg, title: T, world: w, timeout_minutes: 90, inner_limit_seconds: 120 }')));
      expect(derived.problems.map((Problem p) => p.kind),
          <String>['timeout-over-ceiling']);
      expect(derived.problems.single.message, contains('106 minutes'));
    });

    test('slowdown must be a whole number above 0, on a runner and on a value', () {
      expect(() => parseModel(slowModel(runner: ', slowdown: 0')), throwsFormatException);
      expect(() => parseModel(slowModel(runner: ', slowdown: 1.5')), throwsFormatException);
      expect(() => parseModel(slowModel(fs: ' slowdown: 0 ')), throwsFormatException);
    });

    test('inner_limit_seconds is a whole number of seconds above 0', () {
      expect(
        () => parseModel(slowModel(
            check: 't: { group: pkg, title: T, world: w, timeout_minutes: 5, inner_limit_seconds: 0 }')),
        throwsFormatException,
      );
    });

    test('hung without inner_limit_seconds is refused', () {
      expect(
        () => parseModel(slowModel(
            check: 't: { group: pkg, title: T, world: w, timeout_minutes: 5, hung: test-hung }')),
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
  String check = 't: { group: pkg, title: T, world: w, timeout_minutes: 5, inner_limit_seconds: 120 }',
  String row = '{ cell: w/t/here/k1/f1, runner: r1 }',
}) =>
    '''
runners:
  r1: { title: one, at: { where: here }$runner }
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
