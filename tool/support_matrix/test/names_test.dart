import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/names.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/runner_labels.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// The runner-label table the checks read, from the tool's data file.
final Map<String, String> standardLabels = readRunnerLabels('data/runner_labels.txt');

/// [yaml] run through the checks that read the model alone.
List<Problem> modelProblems(String yaml) {
  final Model model = parseModel(yaml, runnerLabels: standardLabels);
  return <Problem>[
    ...checkRunnerLabels(model, standardLabels),
    ...checkNames(model, const <RunRow>[]),
  ];
}

List<String> kinds(List<Problem> problems) =>
    problems.map((Problem p) => p.kind).toList();

void main() {
  group('runner labels', () {
    test('the table holds the standard label of each key it knows', () {
      expect(standardLabels['ubuntu-24.04'], 'ubuntu-x64');
      expect(standardLabels['ubuntu-24.04-arm'], 'ubuntu-arm64');
      expect(standardLabels['macos-15'], 'macos-arm64');
      expect(standardLabels['macos-26'], 'macos-arm64');
      expect(standardLabels['windows-2025-vs2026'], 'windows-x64');
      expect(standardLabels['ubuntu-26.04'], 'ubuntu-x64');
    });

    test('a key of the table needs no label and takes the standard one', () {
      final Model model = parseModel(
        smallModel(
          runners: '  macos-15: { at: { where: here } }',
        ),
        runnerLabels: standardLabels,
      );
      expect(model.runners['macos-15']!.label, 'macos-arm64');
      expect(kinds(checkRunnerLabels(model, standardLabels)), isEmpty);
    });

    test('a label that is not the table\'s is a runner-label naming it', () {
      final List<Problem> problems = modelProblems(
          smallModel(runners: '  macos-15: { label: mac, at: { where: here } }'));
      expect(kinds(problems), <String>['runner-label']);
      expect(problems.single.message, contains('runners.macos-15.label'));
      expect(problems.single.message, contains('macos-arm64'));
    });

    test('a key outside the table keeps its own label', () {
      expect(
          kinds(modelProblems(
              smallModel(runners: '  m1: { label: here, at: { where: here } }'))),
          isEmpty);
    });

    test('two runners of one label outside the table are refused', () {
      final List<Problem> problems = modelProblems(smallModel(
        runners: '''
  m1: { label: here, at: { where: here } }
  m2: { label: here, at: { where: there } }''',
      ));
      expect(kinds(problems), <String>['duplicate-runner-label']);
      expect(problems.single.message, contains('runners.m1 and runners.m2'));
    });

    test('a label the table shares between two keys is no duplicate', () {
      expect(
          kinds(modelProblems('''
runners:
  ubuntu-24.04: { at: { where: here } }
  ubuntu-26.04: { at: { where: here } }
checks:
  t: { kind: pkg, label: T, world: w, timeout: 5 }
worlds:
  w:
    factors:
      check: { from: check }
rows: []
''')),
          isEmpty);
    });
  });

  group('bad-label', () {
    for (final String bad in <String>['', ' x', 'x ', 'Web (beta)', 'a[b]', 'k: v']) {
      test('a check, value and runner label refuse "$bad"', () {
        expect(
            kinds(modelProblems(smallModel(
                checks: '  t: { kind: pkg, label: "$bad", world: w, timeout: 5 }'))),
            contains('bad-label'));
        expect(
            kinds(modelProblems(smallModel(
                runners: '  m1: { label: "$bad", at: { where: here } }'))),
            contains('bad-label'));
        expect(
            kinds(modelProblems(smallModel(
                factors: '      a: { values: { x: { label: "$bad" } } }'))),
            contains('bad-label'));
      });
    }

    test('a label holding only the characters of its own words passes', () {
      expect(
          kinds(modelProblems(smallModel(
              factors: '      a: { values: { x: { label: "iOS 15.4" } } }'))),
          isEmpty);
    });

    test('a local check has no label to refuse', () {
      expect(
          kinds(modelProblems(smallModel(
              checks: '  t: { kind: pkg, label: T, world: w, timeout: 5 }\n'
                  '  phone: { local: needs a phone }'))),
          isEmpty);
    });
  });

  group('bad-kind', () {
    test('a kind outside lower-case letters, digits and hyphens is refused', () {
      for (final String bad in <String>['Pkg', 'pkg x', 'pkg_x', 'pkg:', '-pkg', 'pkg-']) {
        expect(kinds(modelProblems(smallModel(
            checks: '  t: { kind: "$bad", label: T, world: w, timeout: 5 }'))),
            contains('bad-kind'),
            reason: 'kind "$bad"');
      }
    });

    test('a kind of letters, digits and hyphens passes', () {
      expect(
          kinds(modelProblems(smallModel(
              checks: '  t: { kind: make-target2, label: T, world: w, timeout: 5 }'))),
          isEmpty);
    });
  });

  group('duplicate-value-label', () {
    test('two values with one label are refused, by name or by writing', () {
      expect(
          kinds(modelProblems(smallModel(
              factors: '''
      a:
        values:
          x: { label: Same }
          y: { label: Same }'''))),
          <String>['duplicate-value-label']);
      expect(
          kinds(modelProblems(smallModel(factors: '''
      a:
        values:
          x: {}
          y: { label: x }'''))),
          <String>['duplicate-value-label']);
    });

    test('one label per value passes, across factors alike', () {
      expect(
          kinds(modelProblems(smallModel(factors: '''
      a: { values: { x: { label: One } } }
      b: { values: { y: { label: One } } }'''))),
          isEmpty);
    });
  });

  group('label_base', () {
    test('a factor with label_base names its base value in the row name', () {
      final Model model = parseModel(smallModel(
        factors: '''
      a: { arg: A, label_base: true, values: { a1: { label: The one }, a2: { label: The two } } }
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
      a: { arg: A, values: { a1: { label: The one }, a2: { label: The two } } }
      b: { arg: B, values: [b1, b2] }
      c: { arg: C, values: [c1, c2] }''',
        rows: <String>[smallRow('a1', 'b1', 'c1')],
      ));
      expect(deriveRows(model).rows.single.name, 'pkg: T (here)');
    });

    test('label_base stays a base for the class computation', () {
      final Model model = parseModel(smallModel(
        factors: '''
      a: { arg: A, label_base: true, values: [a1, a2] }
      b: { arg: B, values: [b1, b2] }
      c: { arg: C, values: [c1, c2] }''',
        rows: <String>[smallRow('a1', 'b2', 'c2')],
      ));
      final RunRow row = deriveRows(model).rows.single;
      expect(row.name, 'pkg: T a1, b2, c2 (here) [pair-wise]');
      expect(row.args, <String>['B=b2', 'C=c2']);
    });

    test('only a factor the row chooses has a label_base, and it is a flag', () {
      expect(() => parseModel(smallModel(
              factors: '      a: { from: runner, label_base: true, values: [a1] }')),
          throwsFormatException);
      expect(() => parseModel(smallModel(
              factors: '      a: { label_base: yes, values: [a1] }')),
          throwsFormatException);
    });
  });

  group('long-name', () {
    test('a row name over 100 characters is refused, up to it is not', () {
      // The name is `pkg: <label> (here)`: twelve characters around the label.
      final Model over = parseModel(smallModel(
        checks: '  t: { kind: pkg, label: ${'n' * 89}, world: w, timeout: 5 }',
        rows: <String>[smallRow('a1', 'b1', 'c1')],
      ));
      final Model at = parseModel(smallModel(
        checks: '  t: { kind: pkg, label: ${'n' * 88}, world: w, timeout: 5 }',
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
