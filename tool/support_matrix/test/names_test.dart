import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/names.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/places.dart';
import 'package:support_matrix/src/runner_labels.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// The runner-title table the checks read, from the tool's data file.
final Places places = readPlaces('data/places.json');
final Map<String, String> standardLabels = places.titles;

/// [yaml] run through the checks that read the model alone.
List<Problem> modelProblems(String yaml) {
  final Model model = parseModel(yaml, places: places);
  return <Problem>[
    ...checkRunnerLabels(model, standardLabels),
    ...checkNames(model, const <RunRow>[]),
  ];
}

List<String> kinds(List<Problem> problems) =>
    problems.map((Problem p) => p.kind).toList();

void main() {
  group('runner labels', () {
    test('the table holds the standard title of each key it knows', () {
      expect(standardLabels['ubuntu-24.04'], 'ubuntu-x64');
      expect(standardLabels['ubuntu-24.04-arm'], 'ubuntu-arm64');
      expect(standardLabels['macos-15'], 'macos-arm64');
      expect(standardLabels['macos-26'], 'macos-arm64');
      expect(standardLabels['xcode-27'], 'macos-arm64');
      expect(standardLabels['windows-2025-vs2026'], 'windows-x64');
      expect(standardLabels['ubuntu-26.04'], 'ubuntu-x64');
    });

    test('a key of the table needs no title and takes the standard one', () {
      final Model model = parseModel(
        smallModel(
          runners: '  macos-15: { at: { where: here } }',
        ),
        places: places,
      );
      expect(model.runners['macos-15']!.title, 'macos-arm64');
      expect(kinds(checkRunnerLabels(model, standardLabels)), isEmpty);
    });

    test('a title that is not the table\'s is a runner-title naming it', () {
      final List<Problem> problems = modelProblems(
          smallModel(runners: '  macos-15: { title: mac, at: { where: here } }'));
      expect(kinds(problems), <String>['runner-title']);
      expect(problems.single.message, contains('runners.macos-15.title'));
      expect(problems.single.message, contains('macos-arm64'));
    });

    test('a key outside the table keeps its own title', () {
      expect(
          kinds(modelProblems(
              smallModel(runners: '  m1: { title: here, at: { where: here } }'))),
          isEmpty);
    });

    test('two runners of one title outside the table are refused', () {
      final List<Problem> problems = modelProblems(smallModel(
        runners: '''
  m1: { title: here, at: { where: here } }
  m2: { title: here, at: { where: there } }''',
      ));
      expect(kinds(problems), <String>['duplicate-runner-title']);
      expect(problems.single.message, contains('runners.m1 and runners.m2'));
    });

    test('a title the table shares between two keys is no duplicate', () {
      expect(
          kinds(modelProblems('''
runners:
  ubuntu-24.04: { at: { where: here } }
  ubuntu-26.04: { at: { where: here } }
checks:
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
worlds:
  w:
    factors:
      check: { from: check }
rows: []
''')),
          isEmpty);
    });
  });

  group('bad-title', () {
    for (final String bad in <String>['', ' x', 'x ', 'Web (beta)', 'a[b]', 'k: v']) {
      test('a check, value and runner title refuse "$bad"', () {
        expect(
            kinds(modelProblems(smallModel(
                checks: '  t: { group: pkg, title: "$bad", world: w, timeout_minutes: 5 }'))),
            contains('bad-title'));
        expect(
            kinds(modelProblems(smallModel(
                runners: '  m1: { title: "$bad", at: { where: here } }'))),
            contains('bad-title'));
        expect(
            kinds(modelProblems(smallModel(
                factors: '      a: { values: { x: { title: "$bad" } } }'))),
            contains('bad-title'));
      });
    }

    test('a title holding only the characters of its own words passes', () {
      expect(
          kinds(modelProblems(smallModel(
              factors: '      a: { values: { x: { title: "iOS 15.4" } } }'))),
          isEmpty);
    });

    test('a local check has no title to refuse', () {
      expect(
          kinds(modelProblems(smallModel(
              checks: '  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }\n'
                  '  phone: { local: needs a phone }'))),
          isEmpty);
    });
  });

  group('bad-group', () {
    test('a group outside lower-case letters, digits and hyphens is refused', () {
      for (final String bad in <String>['Pkg', 'pkg x', 'pkg_x', 'pkg:', '-pkg', 'pkg-']) {
        expect(kinds(modelProblems(smallModel(
            checks: '  t: { group: "$bad", title: T, world: w, timeout_minutes: 5 }'))),
            contains('bad-group'),
            reason: 'group "$bad"');
      }
    });

    test('a kind of letters, digits and hyphens passes', () {
      expect(
          kinds(modelProblems(smallModel(
              checks: '  t: { group: make-target2, title: T, world: w, timeout_minutes: 5 }'))),
          isEmpty);
    });
  });

  group('duplicate-value-title', () {
    test('two values with one title are refused, by name or by writing', () {
      expect(
          kinds(modelProblems(smallModel(
              factors: '''
      a:
        values:
          x: { title: Same }
          y: { title: Same }'''))),
          <String>['duplicate-value-title']);
      expect(
          kinds(modelProblems(smallModel(factors: '''
      a:
        values:
          x: {}
          y: { title: x }'''))),
          <String>['duplicate-value-title']);
    });

    test('one title per value passes, across factors alike', () {
      expect(
          kinds(modelProblems(smallModel(factors: '''
      a: { values: { x: { title: One } } }
      b: { values: { y: { title: One } } }'''))),
          isEmpty);
    });
  });

  group('title_base', () {
    test('a factor with title_base names its base value in the row name', () {
      final Model model = parseModel(smallModel(
        factors: '''
      a: { arg: A, title_base: true, values: { a1: { title: The one }, a2: { title: The two } } }
      b: { arg: B, values: [b1, b2] }
      c: { arg: C, values: [c1, c2] }''',
        rows: <String>[smallRow('a1', 'b1', 'c1')],
      ));
      final Derived derived = deriveRows(model);
      expect(derived.problems, isEmpty);
      expect(derived.rows.single.name, 'pkg: T The one (here)');
    });

    test('a factor without it leaves the base value unnamed', () {
      final Model model = parseModel(smallModel(
        factors: '''
      a: { arg: A, values: { a1: { title: The one }, a2: { title: The two } } }
      b: { arg: B, values: [b1, b2] }
      c: { arg: C, values: [c1, c2] }''',
        rows: <String>[smallRow('a1', 'b1', 'c1')],
      ));
      expect(deriveRows(model).rows.single.name, 'pkg: T (here)');
    });

    test('title_base stays a base for the class computation', () {
      final Model model = parseModel(smallModel(
        factors: '''
      a: { arg: A, title_base: true, values: [a1, a2] }
      b: { arg: B, values: [b1, b2] }
      c: { arg: C, values: [c1, c2] }''',
        rows: <String>[smallRow('a1', 'b2', 'c2')],
      ));
      final RunRow row = deriveRows(model).rows.single;
      expect(row.name, 'pkg: T a1, b2, c2 (here) [pairwise]');
      expect(row.args, <String>['B=b2', 'C=c2']);
    });

    test('only a factor the row chooses has a title_base, and it is a flag', () {
      expect(() => parseModel(smallModel(
              factors: '      a: { from: runner, title_base: true, values: [a1] }')),
          throwsFormatException);
      expect(() => parseModel(smallModel(
              factors: '      a: { title_base: yes, values: [a1] }')),
          throwsFormatException);
    });
  });

  group('long-name', () {
    test('a row name over 100 characters is refused, up to it is not', () {
      // The name is `pkg: <title> (here)`: twelve characters around the title.
      final Model over = parseModel(smallModel(
        checks: '  t: { group: pkg, title: ${'n' * 89}, world: w, timeout_minutes: 5 }',
        rows: <String>[smallRow('a1', 'b1', 'c1')],
      ));
      final Model at = parseModel(smallModel(
        checks: '  t: { group: pkg, title: ${'n' * 88}, world: w, timeout_minutes: 5 }',
        rows: <String>[smallRow('a1', 'b1', 'c1')],
      ));
      final List<Problem> problems =
          checkNames(over, deriveRows(over).rows);
      expect(kinds(problems), <String>['long-name']);
      expect(problems.single.message, contains('101 characters'));
      expect(checkNames(at, deriveRows(at).rows), isEmpty);
    });
  });
}
