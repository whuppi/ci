import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/places.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/tables.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// A model whose world `w` has one free factor `level` reading a table.
/// [map] is the `values_from` body, [factorExtra] further factor keys,
/// [runners] the `runners:` body and [rows] the entries of the top-level
/// `rows:` list.
String tableModel({
  String map = '''
          file: levels.txt
          value: level
          title: "API {level}"
          class: class
          keys: { api-level: "{level}" }''',
  String factorExtra = '',
  String runners = '''
  u1: { title: here, at: { where: linux } }
  u2: { title: there, at: { where: linux } }''',
  List<String> rows = const <String>[],
}) {
  return '''
runners:
$runners
checks:
  t: { group: capability, title: Phone, world: w, timeout_minutes: 5 }
worlds:
  w:
    view: [where]
    factors:
      check: { from: check }
      where: { from: runner, values: [linux] }
      level:
        values_from:
$map
$factorExtra
rows:${rows.isEmpty ? ' []' : '\n${rows.map((String r) => '  - $r').join('\n')}'}
''';
}

/// The levels table in the shape the repository's own one has.
const String levelsText = '''
# The levels, one per line.
# columns: level tag class
21	default	base
22	default	
30	aosp_atd	base
''';

/// A table whose `walk` column groups three lines into two walks, the `b`
/// lines split by an `a` line when the order is crossed.
const String walkByText = '''
# columns: level tag class walk
15.2	default		15
15.4	default		15
16.0	default		16
''';

/// The script a walking factor's `walk_limits` names: two limits, declared in
/// its block of limit lines.
const String walkScript = r'''
: "${VERSION:=1500}"   # one version
: "${REMOVAL:=300}"   # one removal
''';

/// Parses [yaml] and reads its tables from [text], the levels table by default;
/// the file `boot.sh` is [walkScript].
Expanded filled(String yaml, [String? text]) => expandTables(parseModel(yaml),
    readFile: (String path) =>
        path == 'boot.sh' ? walkScript : text ?? levelsText);

List<String> kinds(List<Problem> problems) =>
    problems.map((Problem p) => p.kind).toList();

List<String> rowLines(Model model) => deriveRows(model)
    .rows
    .map((RunRow r) =>
        '${r.name} | ${rowClassName(r.rowClass)} | ${r.cells.join(',')}')
    .toList();

void main() {
  test('a model with tables keeps the places it was read with', () {
    final Places places = readPlaces('data/places.json');
    final Expanded out = expandTables(parseModel(tableModel(), places: places),
        readFile: (String path) => levelsText);
    expect(out.model.places, same(places));
  });

  group('the table file', () {
    test('a good table fills values, labels, keys and classes in order', () {
      final Expanded result = filled(tableModel());
      expect(result.problems, isEmpty);
      final Factor level = result.model.worlds.single.factors.last;
      expect(level.valueNames, <String>['21', '22', '30']);
      expect(level.valueNamed('21').title, 'API 21');
      expect(level.valueNamed('21').keys,
          <String, String>{'api-level': '21'});
      expect(level.valueNamed('21').tableClass, RowClass.base);
      expect(level.valueNamed('22').tableClass, isNull);
      expect(level.valueNamed('30').tableClass, RowClass.base);
      expect(level.valueNamed('21').tableRunner, isNull);
      expect(level.namesValues, isTrue);
    });

    test('a file without a columns line is bad-table', () {
      final Expanded result = expandTables(parseModel(tableModel()),
          readFile: (String path) => '# only a comment\n21\tdefault\tbase\n');
      expect(kinds(result.problems), <String>['bad-table']);
      expect(result.problems.single.message, contains('no "# columns:" line'));
    });

    test('an empty file is bad-table', () {
      final Expanded result = expandTables(parseModel(tableModel()),
          readFile: (String path) => '');
      expect(kinds(result.problems), <String>['bad-table']);
      expect(result.problems.single.message, contains('is empty'));
    });

    test('a mapped column the header lacks is bad-table', () {
      final Expanded result = filled(tableModel(map: '''
          file: levels.txt
          value: level
          class: rank'''));
      expect(kinds(result.problems), <String>['bad-table']);
      expect(result.problems.single.message, contains('names no column "rank"'));
    });

    test('a placeholder naming no column is bad-table', () {
      final Expanded result = filled(tableModel(map: '''
          file: levels.txt
          value: level
          title: "API {ver}"'''));
      expect(kinds(result.problems), <String>['bad-table']);
      expect(result.problems.single.message, contains('names no column "ver"'));
    });

    test('a value listed twice is bad-table', () {
      final Expanded result = expandTables(parseModel(tableModel()),
          readFile: (String path) =>
              '# columns: level tag class\n21\tdefault\tbase\n21\tdefault\tbase\n');
      expect(kinds(result.problems), <String>['bad-table']);
      expect(result.problems.single.message, contains('listed twice'));
    });

    test('a class word outside the four is bad-table', () {
      final Expanded result = expandTables(parseModel(tableModel()),
          readFile: (String path) =>
              '# columns: level tag class\n21\tdefault\trare\n');
      expect(kinds(result.problems), <String>['bad-table']);
      expect(result.problems.single.message, contains('"rare" is not a class a table types'));
    });

    test('a line with another number of fields is bad-table naming its line', () {
      final Expanded result = expandTables(parseModel(tableModel()),
          readFile: (String path) => '# columns: level tag class\n21\tdefault\n');
      expect(kinds(result.problems), <String>['bad-table']);
      expect(result.problems.single.message, contains('line 2'));
    });

    test('a value that is not a name is bad-table', () {
      final Expanded result = expandTables(parseModel(tableModel()),
          readFile: (String path) =>
              '# columns: level tag class\n21 x\tdefault\tbase\n');
      expect(kinds(result.problems), <String>['bad-table']);
      expect(result.problems.single.message, contains('"21 x" is not a name'));
    });

    test('bases name values of the table, and the first line holds the base', () {
      final Expanded result = filled(tableModel(
          map: '''
          file: levels.txt
          value: level''',
          factorExtra: '        bases: [21, 99]'));
      expect(kinds(result.problems), <String>['bad-table']);
      expect(result.problems.single.message, contains('"99" is not a value'));
      expect(
          kinds(filled(tableModel(
                  map: '''
          file: levels.txt
          value: level''',
                  factorExtra: '        bases: [21]'))
              .problems),
          isEmpty);
    });

    test('a runner column says which line runs on which runner', () {
      final Expanded result = expandTables(parseModel(tableModel()),
          readFile: (String path) =>
              '# columns: level class runner\n21\tbase\tsome-mac\n22\t\tu1\n');
      expect(result.problems, isEmpty);
      final Factor level = result.model.worlds.single.factors.last;
      expect(level.valueNamed('21').tableRunner, 'some-mac');
      expect(level.valueNamed('22').tableRunner, 'u1');
    });

    test('a file that is not there stops the tool, as a missing row_keys file does',
        () {
      expect(
          () => expandTables(parseModel(tableModel()),
              readFile: (String path) =>
                  throw FormatException('values_from: $path does not exist')),
          throwsFormatException);
    });
  });

  group('the model reads a table', () {
    test('values and values_from cannot both stand', () {
      expect(
          () => parseModel(tableModel(factorExtra: '        values: [21]')),
          throwsFormatException);
    });

    test('only a factor the row chooses reads a table', () {
      expect(
          () => parseModel(tableModel().replaceFirst(
              '      where: { from: runner, values: [linux] }',
              '      where: { from: runner, values: [linux], values_from: { file: levels.txt, value: level } }')),
          throwsFormatException);
      expect(
          () => parseModel(tableModel().replaceFirst(
              '      check: { from: check }',
              '      check: { from: check, values_from: { file: levels.txt, value: level } }')),
          throwsFormatException);
    });

    test('the table maps known keys only, and needs its file and value', () {
      expect(
          () => parseModel(tableModel(map: '          file: levels.txt\n          zzz: x')),
          throwsFormatException);
      expect(
          () => parseModel(tableModel(map: '          value: level')),
          throwsFormatException);
      expect(
          () => parseModel(tableModel(map: '          file: levels.txt')),
          throwsFormatException);
    });
  });

  group('a row cell that ends in *', () {
    test('yields one row per table value, each named and classed by the table', () {
      final Expanded result = filled(tableModel(rows: <String>[
        '{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }',
      ]));
      expect(result.problems, isEmpty);
      expect(rowLines(result.model), <String>[
        'capability: Phone API 21 (here) | base | w/t/linux/21',
        'capability: Phone API 22 (here) [pairwise] | pairwise | w/t/linux/22',
        'capability: Phone API 30 (here) | base | w/t/linux/30',
      ]);
    });

    test('a stated cell at a table value names itself too', () {
      final Expanded result = filled(tableModel(rows: <String>[
        '{ cell: w/t/linux/21, runner: u1, timeout_minutes: 5 }',
      ]));
      expect(result.problems, isEmpty);
      expect(rowLines(result.model),
          <String>['capability: Phone API 21 (here) | base | w/t/linux/21']);
    });

    test('a table class commoner than the computed one is bad-row-class', () {
      final Expanded result = filled(tableModel(rows: <String>[
        '{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }',
        '{ cell: w/t/linux/*, runner: u2, timeout_minutes: 5 }',
      ]));
      // On the second runner every cell repeats a key, so every row computes
      // to portability. The table's typed `base` on 21 and 30 would make those
      // rows commoner, so each needs a why, and neither has one.
      final List<Problem> problems = deriveRows(result.model).problems;
      expect(kinds(problems), <String>['bad-row-class', 'bad-row-class']);
      expect(problems.first.message, contains('its line has no why'));
      expect(problems.last.message, contains('its line has no why'));
    });

    test('a row entry beside a star states no class', () {
      expect(
          () => parseModel(tableModel(
                map: '''
          file: levels.txt
          value: level''',
                rows: <String>[
                  '{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5, job_timeout_minutes: 9, class: ahead }',
                ],
              )),
          throwsFormatException);
    });

    test('a line between the ends that states base says why, and runs in the base run', () {
      final Expanded result = expandTables(
          parseModel(tableModel(rows: <String>[
            '{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }',
          ])),
          readFile: (String path) => '''
# columns: level tag class why
21	default		
22	default	base	a reason the model is told
30	default		
''');
      expect(result.problems, isEmpty);
      final Derived derived = deriveRows(result.model);
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.rowClass),
          <RowClass>[RowClass.base, RowClass.base, RowClass.base]);
    });

    test('a line between the ends that states base without why is bad-row-class', () {
      final Expanded result = expandTables(
          parseModel(tableModel(rows: <String>[
            '{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }',
          ])),
          readFile: (String path) => '''
# columns: level tag class why
21	default		
22	default	base	
30	default		
''');
      final Derived derived = deriveRows(result.model);
      expect(kinds(derived.problems), <String>['bad-row-class']);
      expect(derived.problems.single.message, contains('its line has no why'));
    });

    test('a line with an empty class column leaves the row to compute its own', () {
      final Expanded result = expandTables(
          parseModel(tableModel(rows: <String>[
            '{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }',
            '{ cell: w/t/linux/*, runner: u2, timeout_minutes: 5 }',
          ])),
          readFile: (String path) =>
              '# columns: level tag class\n21\tdefault\t\n22\tdefault\t\n');
      expect(result.problems, isEmpty);
      final Derived derived = deriveRows(result.model);
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => rowClassName(r.rowClass)),
          <String>['base', 'base', 'portability', 'portability']);
    });

    test('a runner column filters the lines to the row runner', () {
      final Expanded result = expandTables(
          parseModel(tableModel(
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }'],
              map: '''
          file: levels.txt
          value: level
          class: class''')),
          readFile: (String path) =>
              '# columns: level class runner\n21\tbase\tsome-mac\n22\t\tu1\n30\tbase\tu1\n');
      final Derived derived = deriveRows(result.model);
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.name), <String>[
        'capability: Phone 22 (here) [pairwise]',
        'capability: Phone 30 (here)',
      ]);
    });

    test('a star at a factor that reads no table is no-such-cell', () {
      final Derived derived = deriveRows(parseModel(smallModel(
          rows: <String>['{ cell: w/t/a1/b1/*, runner: m1, timeout_minutes: 5 }'])));
      expect(kinds(derived.problems), contains('no-such-cell'));
      expect(derived.problems.first.message, contains('reads no table'));
    });

    test('a plain cell keeps its listed-title names free of table words', () {
      final Expanded result = filled(tableModel(rows: <String>[
        '{ cell: w/t/linux/22, runner: u1, timeout_minutes: 5 }',
      ]));
      expect(result.problems, isEmpty);
      expect(
          rowLines(result.model).single, contains('w/t/linux/22'));
      expect(rowLines(result.model).single,
          'capability: Phone API 22 (here) [pairwise] | pairwise | w/t/linux/22');
    });
  });

  group('a table that walks', () {
    const String walkMap = '''
          file: levels.txt
          value: level
          class: class
          title: "Phone {level}"
          walk_by: walk
          walk_title: "Runtimes {walk}"
          walk_limits: { file: boot.sh, each: [VERSION, REMOVAL] }''';
    const String scarceRunners =
        '  u1: { title: here, at: { where: linux }, scarce: "the machines run out" }\n'
        '  u2: { title: there, at: { where: linux } }';

    test('yields one row per walk, on every cell, passing the values joined', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']),
          walkByText);
      expect(result.problems, isEmpty);
      final Derived derived = deriveRows(result.model);
      expect(derived.problems, isEmpty);
      // The table's ends, 15.2 and 16.0, are one-value base rows; the walk of
      // the values between them is 15.4 alone, pairwise.
      expect(rowLines(result.model), <String>[
        'capability: Phone 15.2 (here) | base | w/t/linux/15.2',
        'capability: Phone 16.0 (here) | base | w/t/linux/16.0',
        'capability: Runtimes 15 (here) [pairwise] | pairwise | w/t/linux/15.4',
      ]);
      expect(derived.rows.map((RunRow r) => r.args), <List<String>>[
        <String>['LEVELS=15.2'],
        <String>['LEVELS=16.0'],
        <String>['LEVELS=15.4'],
      ]);
      final Placement placed =
          placeRuns(result.model.worlds.single, derived.rows);
      expect(placed.rowsByCellId['w/t/linux/15.2'],
          <String>['capability: Phone 15.2 (here)']);
      expect(placed.rowsByCellId['w/t/linux/15.4'],
          <String>['capability: Runtimes 15 (here) [pairwise]']);
    });

    test('the rows a line stands for keep all the line says', () {
      const RowSpec line = RowSpec('w/t/linux/*', 'u1', 5, 7, 'why', 'the roadmap line');
      final RowSpec one = line.withCell('w/t/linux/16.0');
      expect(<Object?>[one.cell, one.runner, one.timeoutMinutes, one.virtualMacMinutes, one.noVirtualMac, one.roadmap],
          <Object?>['w/t/linux/16.0', 'u1', 5, 7, 'why', 'the roadmap line']);
    });

    test('a value with a row line of its own leaves its walk', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>[
                '{ cell: w/t/linux/16.0, runner: u1, timeout_minutes: 9 }',
                '{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }',
              ]),
          '''
# columns: level tag class walk
15.2	default		15
16.0	default		16
16.1	default		16
17.0	default		17
''');
      expect(result.problems, isEmpty);
      final Derived derived = deriveRows(result.model);
      expect(derived.problems, isEmpty);
      // The value's own line takes the line's minutes, and the name of a one-value row.
      expect(derived.rows.map((RunRow r) => '${r.name} | ${r.args.single} ${r.timeoutMinutes} ${r.walked}'), <String>[
        'capability: Phone 16.0 (here) [pairwise] | LEVELS=16.0 9 false',
        'capability: Phone 15.2 (here) | LEVELS=15.2 5 false',
        'capability: Phone 17.0 (here) | LEVELS=17.0 5 false',
        'capability: Runtimes 16 (here) [pairwise] | LEVELS=16.1 5 true',
      ]);
    });

    test('a walk is pairwise; the table\'s ends are one-value base rows of their own', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']),
          '''
# columns: level tag class walk
15.2	default		15
16.0	default		16
16.1	default		16
17.0	default		17
''');
      expect(result.problems, isEmpty);
      final Derived derived = deriveRows(result.model);
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => rowClassName(r.rowClass)),
          <String>['base', 'base', 'pairwise']);
      expect(derived.rows.map((RunRow r) => r.walked), <bool>[false, false, true]);
    });

    test('every line of a walking table sits on exactly one row, the ends included', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']),
          walkByText);
      final Derived derived = deriveRows(result.model);
      final List<String> cells = <String>[
        for (final RunRow row in derived.rows) ...row.cells,
      ]..sort();
      expect(cells, <String>['w/t/linux/15.2', 'w/t/linux/15.4', 'w/t/linux/16.0']);
    });

    test('a star on a scarce runner that neither walks nor says each is scarce-unwalked', () {
      final Expanded result = filled(tableModel(
          runners: scarceRunners,
          rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']));
      final Derived derived = deriveRows(result.model);
      expect(kinds(derived.problems), contains('scarce-unwalked'));
      expect(derived.problems.first.message,
          contains('the runner is scarce (the machines run out)'));
      expect(derived.problems.first.message, contains('says walks or each'));
    });

    test('each on a scarce runner is one row per value and no problem', () {
      final Expanded result = filled(tableModel(
          map: '''
          file: levels.txt
          value: level
          class: class
          each: "one phone boots one machine"''',
          runners: scarceRunners,
          rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']));
      final Derived derived = deriveRows(result.model);
      expect(derived.problems, isEmpty);
      expect(derived.rows, hasLength(3));
    });

    test('walks on a runner that is not scarce is walk-not-scarce', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']),
          walkByText);
      final Derived derived = deriveRows(result.model);
      expect(kinds(derived.problems), contains('walk-not-scarce'));
      expect(derived.problems.first.message, contains('walk_why'));
    });

    test('walk_why lets a walk form on a runner the model does not mark scarce', () {
      final Expanded result = filled(
          tableModel(
              map: '''
          file: levels.txt
          value: level
          class: class
          title: "Phone {level}"
          walk_by: walk
          walk_title: "Runtimes {walk}"
          walk_why: "the walks share one work folder"
          walk_limits: { file: boot.sh, each: [VERSION, REMOVAL] }''',
              factorExtra: '        arg: LEVELS',
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']),
          walkByText);
      expect(result.problems, isEmpty);
      expect(deriveRows(result.model).problems, isEmpty);
    });

    test('a walk split by another walk in the table is walk-gap', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']),
          '''
# columns: level tag class walk
15.2	default		15
16.0	default		16
15.4	default		15
''');
      expect(kinds(result.problems), <String>['walk-gap']);
      expect(result.problems.single.message, contains('the walk "15"'));
      expect(result.problems.single.message, contains('are not adjacent'));
    });

    test('a line whose walk value is empty is bad-table', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']),
          '''
# columns: level tag class walk
15.2	default		15
15.4	default		
''');
      expect(kinds(result.problems), contains('bad-table'));
      expect(result.problems.first.message, contains('has an empty walk'));
    });

    test('a walk value that is not a name is bad-table', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']),
          '''
# columns: level tag class walk
15.2	default		one two
''');
      expect(kinds(result.problems), contains('bad-table'));
      expect(result.problems.first.message, contains('"one two" is not a name'));
    });

    test('a walk line typed base leaves its walk and becomes a one-value base row', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']),
          '''
# columns: level tag class walk
15.2	default		15
15.4	default	base	15
15.5	default		15
''');
      expect(result.problems, isEmpty);
      final Derived derived = deriveRows(result.model);
      expect(derived.problems.map((Problem p) => p.kind), <String>['bad-row-class']);
      expect(derived.problems.single.message, contains('its line has no why'));
    });

    test('a line typed pairwise is bad-table: a walk is pairwise already', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout_minutes: 5 }']),
          '''
# columns: level tag class walk
15.2	default		15
15.4	default	pairwise	15
''');
      expect(kinds(result.problems), <String>['bad-table']);
      expect(result.problems.single.message, contains('a walk is pairwise already'));
    });

    test('walks, walk_title, each and walk_why are checked at parse', () {
      expect(
          () => parseModel(tableModel(
              map: '''
          file: levels.txt
          value: level
          walk_by: walk''',
              factorExtra: '        arg: LEVELS')),
          throwsFormatException);
      expect(
          () => parseModel(tableModel(
              map: '''
          file: levels.txt
          value: level
          walk_by: walk
          walk_title: "Rows of {other}"''',
              factorExtra: '        arg: LEVELS')),
          throwsFormatException);
      expect(
          () => parseModel(tableModel(
              map: '''
          file: levels.txt
          value: level
          walk_by: walk
          walk_title: "Runtimes {walk}"
          each: "both at once"''',
              factorExtra: '        arg: LEVELS')),
          throwsFormatException);
      expect(
          () => parseModel(tableModel(
              map: '''
          file: levels.txt
          value: level
          walk_by: walk''',
              factorExtra: '')),
          throwsFormatException);
      expect(
          () => parseModel(tableModel(
              map: '''
          file: levels.txt
          value: level
          walk_why: "no walk"''')),
          throwsFormatException);
    });

    test('a walking table without title is refused: its ends need the name of their row', () {
      expect(
          () => parseModel(tableModel(
              map: '''
          file: levels.txt
          value: level
          walk_by: walk
          walk_title: "Runtimes {walk}"''',
              factorExtra: '        arg: LEVELS')),
          throwsA(isA<FormatException>().having(
            (FormatException e) => e.message,
            'message',
            contains('title: is missing'),
          )));
    });

    test('a walking factor must be the last of the world', () {
      expect(
          () => parseModel('''
runners:
  u1: { title: here, at: { where: linux } }
checks:
  t: { group: capability, title: Phone, world: w, timeout_minutes: 5 }
worlds:
  w:
    factors:
      check: { from: check }
      level:
        arg: LEVELS
        values_from: { file: levels.txt, value: level, title: "P {level}", walk_by: walk, walk_title: "P {walk}" }
      last: { values: [a] }
rows: []
'''),
          throwsA(isA<FormatException>().having(
            (FormatException e) => e.message,
            'message',
            contains('walk_by: a walking factor must be the last'),
          )));
    });
  });
}
