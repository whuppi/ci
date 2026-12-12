import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/tables.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// A model whose world `w` has one free factor `level` reading a table.
/// [map] is the `values_from` body, [factorExtra] further factor keys and
/// [rows] the entries of the top-level `rows:` list.
String tableModel({
  String map = '''
          file: levels.txt
          value: level
          label: "API {level}"
          class: class
          capabilities: { api-level: "{level}" }''',
  String factorExtra = '',
  List<String> rows = const <String>[],
}) {
  return '''
runners:
  u1: { label: here, at: { where: linux } }
  u2: { label: there, at: { where: linux } }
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

/// Parses [yaml] and reads its tables from the fixed text.
Expanded filled(String yaml) =>
    expandTables(parseModel(yaml), readFile: (String path) => levelsText);

List<String> kinds(List<Problem> problems) =>
    problems.map((Problem p) => p.kind).toList();

List<String> rowLines(Model model) => deriveRows(model)
    .rows
    .map((RunRow r) => '${r.name} | ${rowClassName(r.rowClass)} | ${r.cell}')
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
}
