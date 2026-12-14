import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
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
          label: "API {level}"
          class: class
          capabilities: { api-level: "{level}" }''',
  String factorExtra = '',
  String runners = '''
  u1: { label: here, at: { where: linux } }
  u2: { label: there, at: { where: linux } }''',
  List<String> rows = const <String>[],
}) {
  return '''
runners:
$runners
checks:
  t: { kind: capability, label: Phone, world: w, timeout: 5 }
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
22	default	pair-wise
30	aosp_atd	base
''';

/// A table whose `walk` column groups three lines into two walks, the `b`
/// lines split by an `a` line when the order is crossed.
const String walkByText = '''
# columns: level tag class walk
15.2	default	pair-wise	15
15.4	default	pair-wise	15
16.0	default	pair-wise	16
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
  group('the table file', () {
    test('a good table fills values, labels, capabilities and classes in order', () {
      final Expanded result = filled(tableModel());
      expect(result.problems, isEmpty);
      final Factor level = result.model.worlds.single.factors.last;
      expect(level.valueNames, <String>['21', '22', '30']);
      expect(level.valueNamed('21').label, 'API 21');
      expect(level.valueNamed('21').capabilities,
          <String, String>{'api-level': '21'});
      expect(level.valueNamed('21').tableClass, RowClass.base);
      expect(level.valueNamed('22').tableClass, RowClass.pairWise);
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
          label: "API {ver}"'''));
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
      expect(result.problems.single.message, contains('"rare" is not a row class'));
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
              '# columns: level class runner\n21\tbase\tsome-mac\n22\tpair-wise\tu1\n');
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
        '{ cell: w/t/linux/*, runner: u1, timeout: 5 }',
      ]));
      expect(result.problems, isEmpty);
      expect(rowLines(result.model), <String>[
        'capability: Phone API 21 (here) | base | w/t/linux/21',
        'capability: Phone API 22 (here) [pair-wise] | pair-wise | w/t/linux/22',
        'capability: Phone API 30 (here) | base | w/t/linux/30',
      ]);
    });

    test('a stated cell at a table value names itself too', () {
      final Expanded result = filled(tableModel(rows: <String>[
        '{ cell: w/t/linux/21, runner: u1, timeout: 5 }',
      ]));
      expect(result.problems, isEmpty);
      expect(rowLines(result.model),
          <String>['capability: Phone API 21 (here) | base | w/t/linux/21']);
    });

    test('a table class commoner than the computed one is bad-row-class', () {
      final Expanded result = filled(tableModel(rows: <String>[
        '{ cell: w/t/linux/*, runner: u1, timeout: 5 }',
        '{ cell: w/t/linux/*, runner: u2, timeout: 5 }',
      ]));
      // On the second runner every cell repeats a key, so every row computes
      // to portability; the table's own `base` would place those rows in a
      // commoner run than the one the model already gives them.
      expect(kinds(deriveRows(result.model).problems),
          <String>['bad-row-class', 'bad-row-class']);
      expect(
          deriveRows(result.model).problems.first.message,
          contains(
              'the table class "base" runs the row in every run "portability"'));
    });

    test('an entry class beside a star applies where the table names none', () {
      final Expanded result = filled(tableModel(
        map: '''
          file: levels.txt
          value: level''',
        rows: <String>[
          '{ cell: w/t/linux/*, runner: u1, timeout: 5, class: ahead }',
        ],
      ));
      expect(result.problems, isEmpty);
      expect(rowLines(result.model), <String>[
        'capability: Phone 21 (here) [ahead] | ahead | w/t/linux/21',
        'capability: Phone 22 (here) [ahead] | ahead | w/t/linux/22',
        'capability: Phone 30 (here) [ahead] | ahead | w/t/linux/30',
      ]);
    });

    test('a line with an empty class column leaves the row to compute its own', () {
      final Expanded result = expandTables(
          parseModel(tableModel(rows: <String>[
            '{ cell: w/t/linux/*, runner: u1, timeout: 5 }',
            '{ cell: w/t/linux/*, runner: u2, timeout: 5 }',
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
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout: 5 }'],
              map: '''
          file: levels.txt
          value: level
          class: class''')),
          readFile: (String path) =>
              '# columns: level class runner\n21\tbase\tsome-mac\n22\tpair-wise\tu1\n30\tbase\tu1\n');
      final Derived derived = deriveRows(result.model);
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.name), <String>[
        'capability: Phone 22 (here) [pair-wise]',
        'capability: Phone 30 (here)',
      ]);
    });

    test('a star at a factor that reads no table is no-such-cell', () {
      final Derived derived = deriveRows(parseModel(smallModel(
          rows: <String>['{ cell: w/t/a1/b1/*, runner: m1, timeout: 5 }'])));
      expect(kinds(derived.problems), contains('no-such-cell'));
      expect(derived.problems.first.message, contains('reads no table'));
    });

    test('a plain cell keeps its listed-label names free of table words', () {
      final Expanded result = filled(tableModel(rows: <String>[
        '{ cell: w/t/linux/22, runner: u1, timeout: 5 }',
      ]));
      expect(result.problems, isEmpty);
      expect(
          rowLines(result.model).single, contains('w/t/linux/22'));
      expect(rowLines(result.model).single,
          'capability: Phone API 22 (here) [pair-wise] | pair-wise | w/t/linux/22');
    });
  });

  group('a table that walks', () {
    const String walkMap = '''
          file: levels.txt
          value: level
          class: class
          walk_by: walk
          walk_label: "Runtimes {walk}"
          walk_limits: { file: boot.sh, each: [VERSION, REMOVAL] }''';
    const String scarceRunners =
        '  u1: { label: here, at: { where: linux }, scarce: "the machines run out" }\n'
        '  u2: { label: there, at: { where: linux } }';

    test('yields one row per walk, on every cell, passing the values joined', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout: 5 }']),
          walkByText);
      expect(result.problems, isEmpty);
      final Derived derived = deriveRows(result.model);
      expect(derived.problems, isEmpty);
      expect(rowLines(result.model), <String>[
        'capability: Runtimes 15 (here) [pair-wise] | pair-wise | w/t/linux/15.2,w/t/linux/15.4',
        'capability: Runtimes 16 (here) [pair-wise] | pair-wise | w/t/linux/16.0',
      ]);
      expect(derived.rows.first.args, <String>['LEVELS=15.2,15.4']);
      expect(derived.rows.last.args, <String>['LEVELS=16.0']);
      final Placement placed =
          placeRuns(result.model.worlds.single, derived.rows);
      expect(placed.rowsByCellId['w/t/linux/15.2'],
          <String>['capability: Runtimes 15 (here) [pair-wise]']);
      expect(placed.rowsByCellId['w/t/linux/15.4'],
          <String>['capability: Runtimes 15 (here) [pair-wise]']);
    });

    test('a star on a scarce runner that neither walks nor says each is scarce-unwalked', () {
      final Expanded result = filled(tableModel(
          runners: scarceRunners,
          rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout: 5 }']));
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
          rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout: 5 }']));
      final Derived derived = deriveRows(result.model);
      expect(derived.problems, isEmpty);
      expect(derived.rows, hasLength(3));
    });

    test('walks on a runner that is not scarce is walk-not-scarce', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout: 5 }']),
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
          walk_by: walk
          walk_label: "Runtimes {walk}"
          walk_why: "the walks share one work folder"
          walk_limits: { file: boot.sh, each: [VERSION, REMOVAL] }''',
              factorExtra: '        arg: LEVELS',
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout: 5 }']),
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
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout: 5 }']),
          '''
# columns: level tag class walk
15.2	default	pair-wise	15
16.0	default	pair-wise	16
15.4	default	pair-wise	15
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
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout: 5 }']),
          '''
# columns: level tag class walk
15.2	default	pair-wise	15
15.4	default	pair-wise	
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
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout: 5 }']),
          '''
# columns: level tag class walk
15.2	default	pair-wise	one two
''');
      expect(kinds(result.problems), contains('bad-table'));
      expect(result.problems.first.message, contains('"one two" is not a name'));
    });

    test('a walk whose lines carry different classes is walk-mixed-class', () {
      final Expanded result = filled(
          tableModel(
              map: walkMap,
              factorExtra: '        arg: LEVELS',
              runners: scarceRunners,
              rows: <String>['{ cell: w/t/linux/*, runner: u1, timeout: 5 }']),
          '''
# columns: level tag class walk
15.2	default	base	15
15.4	default	pair-wise	15
''');
      expect(kinds(result.problems), <String>['walk-mixed-class']);
      expect(result.problems.single.message, contains('the walk "15"'));
      expect(
          result.problems.single.message, contains('base and pair-wise'));
    });

    test('walks, walk_label, each and walk_why are checked at parse', () {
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
          walk_label: "Rows of {other}"''',
              factorExtra: '        arg: LEVELS')),
          throwsFormatException);
      expect(
          () => parseModel(tableModel(
              map: '''
          file: levels.txt
          value: level
          walk_by: walk
          walk_label: "Runtimes {walk}"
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

    test('a walking factor must be the last of the world', () {
      expect(
          () => parseModel('''
runners:
  u1: { label: here, at: { where: linux } }
checks:
  t: { kind: capability, label: Phone, world: w, timeout: 5 }
worlds:
  w:
    factors:
      check: { from: check }
      level:
        arg: LEVELS
        values_from: { file: levels.txt, value: level, walk_by: walk, walk_label: "P {walk}" }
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
