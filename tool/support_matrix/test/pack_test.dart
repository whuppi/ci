import 'package:test/test.dart';

import 'package:support_matrix/src/markdown.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/tables.dart';
import 'package:support_matrix/src/types.dart';
import 'package:support_matrix/src/verdict.dart';

/// A table in the packed shape: a class, two costs, and a runner column that
/// hides one line from one runner. The line `3` is `m2`'s, so a row on `m1`
/// walks 1, 2, 4 and 5, and no range may claim 3.
const String hiddenText = '# The values, one per line.\n'
    '# columns: level class minutes disk_gb runner\n'
    '1\tbase\t2\t0\t\n'
    '2\tpair-wise\t6\t4\t\n'
    '3\tpair-wise\t3\t1\tm2\n'
    '4\tpair-wise\t3\t1\t\n'
    '5\tpair-wise\t3\t1\t\n';

/// A table whose ordered fill costs one machine more than a fill that may
/// reorder: 6, 6, 4, 4 minutes against a limit of 10.
const String splitText = '# The values, one per line.\n'
    '# columns: level class minutes disk_gb\n'
    '1\tbase\t2\t0\n'
    '2\tpair-wise\t6\t1\n'
    '3\tpair-wise\t6\t1\n'
    '4\tpair-wise\t4\t1\n'
    '5\tpair-wise\t4\t1\n';

/// A model whose world `w` packs the table: [capacity] is the runner's
/// `capacity` body, [extra] further keys of the packed factor, [checkExtra]
/// further keys of the check and [rows] the row entries.
String packModel({
  String capacity = 'disk_gb: 8',
  String extra = 'arg: RUNTIMES\n'
      '        pack: true\n'
      '        values_from:\n'
      '          file: levels.txt\n'
      '          value: level\n'
      '          class: class\n'
      '          cost: [minutes, disk_gb]',
  String checkExtra = 'walk_margin_minutes: 5',
  String? runners,
  List<String> rows = const <String>['{ cell: w/t/macos/*, runner: m1 }'],
}) {
  final String comma = checkExtra.isEmpty ? '' : ', $checkExtra';
  final String machines = runners ??
      'm1: { label: macos-arm64, at: { where: macos }, capacity: {$capacity} }';
  return '''
runners:
  $machines
checks:
  t: { kind: capability, label: Phone, world: w, timeout: 20$comma }
worlds:
  w:
    view: [where]
    factors:
      check: { from: check }
      where: { from: runner, values: [linux, macos] }
      level:
        $extra
rows:
${rows.map((String r) => '  - $r').join('\n')}
''';
}

/// The model of [yaml] with its table read from [text].
Model packed(String yaml, {String text = 'hidden'}) => expandTables(
      parseModel(yaml),
      readFile: (String path) => text == 'hidden' ? hiddenText : splitText,
    ).model;

/// The model, its table read, and every problem of both stages.
(Model, List<Problem>) packedWithProblems(String yaml, {String text = 'hidden'}) {
  final Expanded expanded = expandTables(
    parseModel(yaml),
    readFile: (String path) => text == 'hidden' ? hiddenText : splitText,
  );
  return (expanded.model, expanded.problems);
}

List<String> kinds(List<Problem> problems) =>
    problems.map((Problem p) => p.kind).toList();

/// The `pack-*` problems of [yaml], one message per line.
String problemsOf(String yaml, {String text = 'hidden'}) {
  final (Model _, List<Problem> tableProblems) =
      packedWithProblems(yaml, text: text);
  if (tableProblems.isNotEmpty) {
    return tableProblems.map((Problem p) => '${p.kind}: ${p.message}').join('\n');
  }
  final Derived derived = deriveRows(packed(yaml, text: text));
  return derived.problems.map((Problem p) => '${p.kind}: ${p.message}').join('\n');
}

void main() {
  group('the cost columns', () {
    test('a table reads its costs as numbers', () {
      final Expanded result = expandTables(
        parseModel(packModel()),
        readFile: (String path) => hiddenText,
      );
      expect(result.problems, isEmpty);
      final Factor level = result.model.worlds.single.factors.last;
      expect(level.pack, isTrue);
      expect(level.table?.cost, <String>['minutes', 'disk_gb']);
      expect(level.valueNamed('2').costs,
          <String, int>{'minutes': 6, 'disk_gb': 4});
      expect(level.valueNamed('3').tableRunner, 'm2');
    });

    test('a cost that is no number is bad-table', () {
      final Expanded result = expandTables(
        parseModel(packModel()),
        readFile: (String path) =>
            hiddenText.replaceFirst('2\tpair-wise\t6\t4', '2\tpair-wise\tsix\t4'),
      );
      expect(kinds(result.problems), contains('bad-table'));
      expect(result.problems.first.message,
          contains('the cost "six" of minutes is not a whole number'));
    });

    test('a cost column the header lacks is bad-table', () {
      final Expanded result = expandTables(
        parseModel(packModel()),
        readFile: (String path) => hiddenText.replaceFirst(
            '# columns: level class minutes disk_gb runner',
            '# columns: level class minutes gb runner'),
      );
      expect(kinds(result.problems), contains('bad-table'));
      expect(result.problems.first.message, contains('names no column "disk_gb"'));
    });
  });

  group('the packer', () {
    test('a packed * row is one row per pack, with the pack in the arg', () {
      final Derived derived = deriveRows(packed(packModel()));
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.name), <String>[
        'capability: Phone 1 (macos-arm64)',
        'capability: Phone 2, 4, 5 (macos-arm64) [pair-wise]',
      ]);
      final RunRow pack = derived.rows.last;
      expect(pack.cells, <String>['w/t/macos/2', 'w/t/macos/4', 'w/t/macos/5']);
      expect(pack.args, <String>['RUNTIMES=2:6:4,4:3:1,5:3:1', 'CAPACITY_GB=8']);
      expect(pack.timeout, 20);
      expect(pack.pack!.minutes, 12);
      expect(pack.pack!.diskGb, 6);
    });

    test('three or more adjacent values name a range', () {
      final Derived derived = deriveRows(packed(
        packModel(
            capacity: 'disk_gb: 20', checkExtra: 'walk_margin_minutes: 1'),
        text: 'split',
      ));
      final RunRow middle = derived.rows[1];
      expect(middle.cells, <String>['w/t/macos/2', 'w/t/macos/3', 'w/t/macos/4']);
      expect(middle.name, 'capability: Phone 2 to 4 (macos-arm64) [pair-wise]');
      expect(derived.rows.last.cells, <String>['w/t/macos/5']);
    });

    test('a range never claims a line the row does not walk', () {
      final Derived derived = deriveRows(packed(
        packModel(capacity: 'disk_gb: 20', checkExtra: 'walk_margin_minutes: 10'),
      ));
      // 3 belongs to another runner, so 2 and 4 are not adjacent in the table
      // even though they share a pack, and no range may name 3.
      expect(derived.rows[1].cells, <String>['w/t/macos/2', 'w/t/macos/4']);
      expect(derived.rows[1].name,
          'capability: Phone 2, 4 (macos-arm64) [pair-wise]');
      expect(derived.rows.last.name, 'capability: Phone 5 (macos-arm64) [pair-wise]');
    });

    test('every cell of a pack is a run cell of the row', () {
      final Model model = packed(packModel());
      final Derived derived = deriveRows(model);
      final WorldReport report = judge(model.worlds.single, derived.rows, null);
      final Map<String, Verdict> byId = <String, Verdict>{
        for (final Verdict verdict in report.verdicts) verdict.cell.id: verdict,
      };
      for (final RunRow row in derived.rows) {
        for (final String id in row.cells) {
          expect(byId[id]!.proof, Proof.run, reason: id);
          expect(byId[id]!.rows, <String>[row.name]);
        }
      }
    });

    test('the count of machines is printed with the count without order', () {
      expect(deriveRows(packed(packModel())).machines.single.line,
          'w.level on m1: 2 machines (2 without order)');
      // The split table at a 10-minute limit: keeping the table's order costs
      // one machine more than a packing that may reorder.
      expect(
          deriveRows(packed(packModel(
                capacity: 'disk_gb: 20',
                checkExtra: 'walk_margin_minutes: 10',
              ), text: 'split'))
              .machines
              .single
              .line,
          'w.level on m1: 4 machines (3 without order)');
    });

    test('a cost with no limit is pack-no-limit', () {
      expect(problemsOf(packModel(capacity: 'gb: 8')),
          contains('pack-no-limit: runners.macos-arm64.capacity: '
              'worlds.w.factors.level costs disk_gb, which no limit bounds'));
    });

    test('a check without a walk margin is pack-no-limit', () {
      expect(problemsOf(packModel(checkExtra: '')),
          contains('pack-no-limit: checks.t.walk_margin_minutes: '
              'worlds.w.factors.level costs minutes, which no limit bounds'));
    });

    test('a walk margin that eats the timeout is pack-no-limit', () {
      expect(problemsOf(packModel(checkExtra: 'walk_margin_minutes: 20')),
          contains('timeout 20 less the walk margin 20 leaves no minutes'));
    });

    test('a limit no cost uses is pack-no-cost', () {
      expect(
          problemsOf(packModel(
              capacity: 'disk_gb: 8, cores: 4',
              runners: 'm1: { label: macos-arm64, at: { where: macos }, '
                  'capacity: {disk_gb: 8, cores: 4} }')),
          contains('pack-no-cost: runners.macos-arm64.capacity.cores'));
    });

    test('a value over a limit alone is pack-over-limit and names itself', () {
      expect(
          problemsOf(packModel(
              capacity: 'disk_gb: 3',
              runners: 'm1: { label: macos-arm64, at: { where: macos }, '
                  'capacity: {disk_gb: 3} }')),
          contains('pack-over-limit: values.2: one machine cannot walk it, '
              '4 of disk_gb passes the limit 3'));
    });

    test('a table without a cost column cannot pack', () {
      expect(
          problemsOf(packModel(extra: 'arg: RUNTIMES\n'
              '        pack: true\n'
              '        values_from:\n'
              '          file: levels.txt\n'
              '          value: level\n'
              '          class: class')),
          contains('pack: the table names no cost column'));
    });

    test('an unpacked table is one row per value and names no machines', () {
      final Derived derived = deriveRows(packed(packModel(extra:
          'arg: RUNTIMES\n'
          '        values_from:\n'
          '          file: levels.txt\n'
          '          value: level\n'
          '          class: class\n'
          '          cost: [minutes, disk_gb]')));
      expect(derived.problems, isEmpty);
      expect(derived.rows, hasLength(4));
      expect(derived.rows[1].args, <String>['RUNTIMES=2']);
      expect(derived.rows[1].cells, hasLength(1));
      expect(derived.machines, isEmpty);
    });
  });

  group('a scarce runner', () {
    String scarceRunners(String scarce) =>
        'm1: { label: macos-arm64, at: { where: macos }, capacity: {disk_gb: 8}, '
        'scarce: "$scarce" }';

    test('an unpacked * row on a scarce runner is scarce-unpacked', () {
      expect(
          problemsOf(packModel(
            runners: scarceRunners('the arm64 shortage, actions/runner-images#15291'),
            extra: 'arg: RUNTIMES\n'
                '        values_from:\n'
                '          file: levels.txt\n'
                '          value: level\n'
                '          class: class\n'
                '          cost: [minutes, disk_gb]',
          )),
          contains('scarce-unpacked: runners.m1.scarce: row w/t/macos/* on m1 '
              'walks every value of worlds.w.factors.level as a row of its own on '
              'a runner this model calls scarce'));
    });

    test('an each with a reason clears it', () {
      expect(
          problemsOf(packModel(
            runners: scarceRunners('the arm64 shortage'),
            extra: 'arg: RUNTIMES\n'
                '        each: "one machine boots one phone"\n'
                '        values_from:\n'
                '          file: levels.txt\n'
                '          value: level\n'
                '          class: class\n'
                '          cost: [minutes, disk_gb]',
          )),
          isNot(contains('scarce-unpacked')));
    });

    test('packing clears it', () {
      expect(
          problemsOf(packModel(runners: scarceRunners('the arm64 shortage'))),
          isNot(contains('scarce-unpacked')));
    });

    test('the jobs of each class on a scarce runner are counted, and written', () {
      final Model model =
          packed(packModel(runners: scarceRunners('the arm64 shortage')));
      final Derived derived = deriveRows(model);
      final List<ScarceJobs> jobs = scarceJobs(model, derived.rows);
      expect(jobs, hasLength(1));
      expect(jobs.single.line,
          'scarce m1: base 1, portability 0, pair-wise 1, ahead 0 jobs');
      final String doc = renderDoc(
        model,
        null,
        derived.rows,
        <WorldReport>[judge(model.worlds.single, derived.rows, null)],
        const <Problem>[],
      );
      expect(doc, contains('## Scarce runners'));
      expect(doc, contains('| `m1` | the arm64 shortage | 1 | 0 | 1 | 0 | 2 |'));
    });
  });

  group('the model keys', () {
    test('a runner reads its capacity, and no scarce where none is stated', () {
      final Model model = parseModel(packModel());
      expect(model.runners['m1']!.capacity, <String, int>{'disk_gb': 8});
      expect(model.runners['m1']!.scarce, isNull);
    });

    test('a capacity of zero or of no number is refused', () {
      expect(
          () => parseModel(packModel(
              runners: 'm1: { label: macos-arm64, at: { where: macos }, '
                  'capacity: {disk_gb: 0} }')),
          throwsA(predicate((Object? e) =>
              e is FormatException &&
              e.message.contains('capacity.disk_gb: must be a whole number above zero'))));
      expect(
          () => parseModel(packModel(
              runners: 'm1: { label: macos-arm64, at: { where: macos }, '
                  'capacity: {disk_gb: eight} }')),
          throwsA(predicate((Object? e) =>
              e is FormatException &&
              e.message.contains('capacity.disk_gb: must be a whole number'))));
    });

    test('a scarce reason of nothing is refused', () {
      expect(
          () => parseModel(packModel(runners: scarce('  '))),
          throwsA(predicate((Object? e) =>
              e is FormatException &&
              e.message.contains('scarce: must be a reason'))));
    });

    test('pack without a table is refused, and pack together with each', () {
      expect(
          () => parseModel(packModel(extra: 'arg: RUNTIMES\n'
              '        pack: true\n'
              '        values: [a, b]')),
          throwsA(predicate((Object? e) =>
              e is FormatException &&
              e.message.contains('only a factor that reads a table packs'))));
      expect(
          () => parseModel(packModel(extra: 'arg: RUNTIMES\n'
              '        pack: true\n'
              '        each: "both"\n'
              '        values_from:\n'
              '          file: levels.txt\n'
              '          value: level')),
          throwsA(predicate((Object? e) =>
              e is FormatException && e.message.contains('not both'))));
    });

    test('a walk margin on a check with no world is refused', () {
      expect(
          () => parseModel('''
runners:
  m1: { label: macos-arm64, at: { where: macos } }
checks:
  t: { kind: capability, label: Phone, timeout: 20, walk_margin_minutes: 5 }
worlds:
  w:
    view: [where]
    factors:
      check: { from: check }
      where: { from: runner, values: [macos] }
rows: []
'''),
          throwsA(predicate((Object? e) =>
              e is FormatException &&
              e.message.contains('the check has no world to pack'))));
    });
  });
}

String scarce(String pad) =>
    'm1: { label: macos-arm64, at: { where: macos }, capacity: {disk_gb: 8}, '
    'scarce: "$pad" }';
