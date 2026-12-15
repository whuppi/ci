import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'package:support_matrix/src/verdict.dart';
import 'helpers.dart';

final List<String> threeRows = <String>[
  smallRow('a1', 'b1', 'c1'),
  smallRow('a1', 'b2', 'c2'),
  smallRow('a2', 'b1', 'c2'),
];

WorldReport report(
  String extra, {
  List<String> rows = const <String>[],
  String? roadmap = 'known item',
}) {
  final Model model = parseModel(smallModel(extra: extra, rows: rows));
  return judge(model.worlds.single, deriveRows(model).rows, roadmap);
}

Map<String, int> kinds(WorldReport report) {
  final Map<String, int> out = <String, int>{};
  for (final Problem problem in report.problems) {
    out[problem.kind] = (out[problem.kind] ?? 0) + 1;
  }
  return out;
}

Map<Verdict?, int> counts(WorldReport report) {
  final Map<Verdict?, int> out = <Verdict?, int>{};
  for (final CellVerdict verdict in report.verdicts) {
    out[verdict.verdict] = (out[verdict.verdict] ?? 0) + 1;
  }
  return out;
}

CellVerdict verdictOf(WorldReport report, String id) =>
    report.verdicts.firstWhere((CellVerdict v) => v.cell.id == id);

const String allArgued = '''
    verdicts:
      - { at: { a: [a1, a2] }, verdict: todo, why: fine, roadmap: known item }''';

void main() {
  group('the fixtures', () {
    final List<RunRow> rows = fixtureRows();
    final String roadmap = fixtureRoadmap();

    test('web: the oracle counts and rule use', () {
      final WorldReport web = judge(fixtureWorld('web'), rows, roadmap);
      expect(web.combinations, 180);
      expect(web.verdicts, hasLength(144));
      expect(counts(web), <Verdict?, int>{
        Verdict.tested: 7,
        Verdict.covered: 1,
        Verdict.todo: 134,
        null: 2,
      });
      final List<int> use = List<int>.filled(5, 0);
      for (final CellVerdict verdict in web.verdicts) {
        final int? rule = verdict.rule;
        if (rule != null) {
          use[rule]++;
        }
      }
      expect(use, <int>[24, 36, 55, 14, 5]);
      expect(kinds(web), <String, int>{'no-verdict': 2});
    });

    test('web: a run verdict names its rows', () {
      final WorldReport web = judge(fixtureWorld('web'), rows, roadmap);
      final CellVerdict run =
          verdictOf(web, 'web/test-web/safari/macos/newest/normal/js');
      expect(run.verdict, Verdict.tested);
      expect(run.rows, <String>['pkg: Web Safari (macos-arm64)']);
    });

    test('web: the iPhone rule is todo, its by is not an argument', () {
      final WorldReport web = judge(fixtureWorld('web'), rows, roadmap);
      final CellVerdict phone =
          verdictOf(web, 'web/test-web/chrome/iphone/newest/normal/js');
      expect(phone.verdict, Verdict.todo);
      expect(phone.rule, 0);
      expect(phone.restsOn, isNull);
    });

    test('native: six runs, sixty upstream and 102 cells without a verdict', () {
      final WorldReport native = judge(fixtureWorld('native'), rows, roadmap);
      expect(native.combinations, 270);
      expect(counts(native),
          <Verdict?, int>{Verdict.tested: 6, Verdict.upstream: 60, null: 102});
      expect(kinds(native), <String, int>{'no-verdict': 102, 'group-not-run': 10});
    });
  });

  group('verdicts', () {
    test('independent turns an uncovered cell into a covered one', () {
      final WorldReport plain = report(allArgued, rows: threeRows);
      expect(verdictOf(plain, 'w/t/a1/b2/c1').verdict, Verdict.todo);
      final WorldReport bare = report('', rows: threeRows);
      expect(verdictOf(bare, 'w/t/a1/b2/c1').verdict, isNull);
      final WorldReport free = report('''
    independent:
      - { factors: [b, c], why: no link }''', rows: threeRows);
      expect(verdictOf(free, 'w/t/a1/b2/c1').verdict, Verdict.covered);
      expect(verdictOf(free, 'w/t/a2/b2/c2').verdict, isNull);
      expect(kinds(bare)['no-verdict'], 4);
      expect(kinds(free)['no-verdict'], 3);
    });

    test('a run cell is never given a rule verdict', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: fine }''', rows: threeRows);
      expect(verdictOf(result, 'w/t/a1/b1/c1').verdict, Verdict.tested);
      expect(verdictOf(result, 'w/t/a1/b1/c1').rule, isNull);
    });

    test('a row on an argued cell with by samples the rule: not stale, and sampled', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1, b: b1, c: c1 }, verdict: argued, why: one, rests_on: { c: c2 } }
      - { at: { a: [a1, a2] }, verdict: upstream, why: three }''', rows: threeRows);
      expect(result.problems, isEmpty);
      expect(verdictOf(result, 'w/t/a1/b1/c1').verdict, Verdict.tested);
      expect(verdictOf(result, 'w/t/a1/b1/c1').sampled, isTrue);
      expect(verdictOf(result, 'w/t/a1/b2/c2').sampled, isFalse);
    });

    test('the first rule that holds wins', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: one }
      - { at: { a: a1 }, verdict: upstream, why: two }
      - { at: { a: a2 }, verdict: untestable, why: three }''');
      expect(verdictOf(result, 'w/t/a1/b1/c1').rule, 0);
      expect(verdictOf(result, 'w/t/a2/b1/c1').verdict, Verdict.untestable);
    });
  });

  group('problems', () {
    test('no-verdict, once per cell', () {
      final WorldReport result = report('');
      expect(kinds(result), <String, int>{'no-verdict': 8});
    });

    test('stale-rule names the rule and its region', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, verdict: todo, why: one, roadmap: known item }
      - { at: { a: a1, b: b1 }, verdict: todo, why: never reached, roadmap: known item }
      - { at: { a: a2 }, verdict: todo, why: three, roadmap: known item }''');
      expect(kinds(result), <String, int>{'stale-rule': 1});
      expect(result.problems.single.message, contains('verdicts[1]'));
      expect(result.problems.single.message, contains('a=a1, b=b1'));
    });

    test('rests-on-missing when the cell a rule rests on does not exist', () {
      final WorldReport result = report('''
    never:
      - { at: { a: a2, b: b2 }, why: gone }
    verdicts:
      - { at: { a: a1 }, verdict: todo, why: one, rests_on: { a: a2, b: b2 }, roadmap: known item }
      - { at: { a: a2 }, verdict: todo, why: two, roadmap: known item }''');
      expect(kinds(result), <String, int>{'rests-on-missing': 4});
    });

    test('rests-on-unjudged when the cell a rule rests on has no verdict', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, verdict: todo, why: one, rests_on: { a: a2 }, roadmap: known item }''');
      expect(kinds(result)['rests-on-unjudged'], 4);
      expect(kinds(result)['no-verdict'], 4);
    });

    test('rests-on-unjudged when the cell a rule rests on rests on another', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, verdict: todo, why: one, rests_on: { c: c2 }, roadmap: known item }
      - { at: { a: a2 }, verdict: todo, why: two, roadmap: known item }''');
      expect(kinds(result), <String, int>{'rests-on-unjudged': 4});
    });

    test('a by cell that is run or judged without a by is fine', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, verdict: todo, why: one, rests_on: { a: a2 }, roadmap: known item }
      - { at: { a: a2 }, verdict: todo, why: two, roadmap: known item }''');
      expect(result.problems, isEmpty);
    });

    test('rests-on-leaves-pairs names an unseen pair the by does not swap', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: one, rests_on: { b: b2 } }''',
          rows: <String>[
            smallRow('a1', 'b1', 'c1'),
            smallRow('a2', 'b1', 'c2'),
            smallRow('a2', 'b2', 'c1'),
          ]);
      expect(kinds(result)['rests-on-leaves-pairs'], isNonZero);
      expect(
          result.problems.map((Problem p) => p.message),
          contains(contains('leaves a=a1 with c=c2 unseen')));
    });

    test('an unseen pair that holds the swapped factor is printed, not refused', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: one, rests_on: { b: b2 } }''',
          rows: <String>[
            smallRow('a1', 'b1', 'c1'),
            smallRow('a1', 'b2', 'c2'),
            smallRow('a2', 'b2', 'c1'),
          ]);
      expect(kinds(result).containsKey('rests-on-leaves-pairs'), isFalse);
      final CellVerdict argued = verdictOf(result, 'w/t/a1/b1/c2');
      expect(argued.verdict, Verdict.argued);
      expect(argued.restsOn, 'w/t/a1/b2/c2');
      expect(argued.unseen, <String>['b=b1 with c=c2']);
    });

    test('an argued by that changes the cell range asks the range check once', () {
      final Model model = parseModel('''
roadmap: road.md
runners:
  m1: { title: here, at: { where: here } }
checks:
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
ranges:
  l: { stated: "1", arch: x, source: "https://example.org/l" }
  m: { stated: "2", arch: x, source: "https://example.org/m" }
worlds:
  w:
    factors:
      check: { from: check }
      a: { arg: A, values: [a1, a2] }
      b:
        range: { by: a, of: { a1: l, a2: m } }
        values:
          b1: {}
          b2: {}
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: one, rests_on: { a: a2 } }
      - { at: { a: a2 }, verdict: todo, why: two, roadmap: known item }
rows: []
''');
      final WorldReport result = judge(
        model.worlds.single,
        deriveRows(model).rows,
        'known item',
        compareRanges: (String range, String other) =>
            <Problem>[Problem('engine-differs', '$range against $other')],
      );
      expect(result.problems.where((Problem p) => p.kind == 'engine-differs').map((Problem p) => p.message),
          <String>['l against m']);
    });

    test('rests-on-other-artifact when the by cell ships another file', () {
      final Model model = parseModel(smallModel(extra: '''
    artifacts: { file: tool/artifacts.txt, value: file, at: { a: arch } }
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: one, rests_on: { a: a2 } }
      - { at: { a: a2 }, verdict: todo, why: two, roadmap: known item }'''));
      final WorldReport result = judge(
        model.worlds.single,
        deriveRows(model).rows,
        'known item',
        artifacts: <Map<String, String>>[
          <String, String>{'arch': 'a1', 'file': 'f1.bin'},
          <String, String>{'arch': 'a2', 'file': 'f2.bin'},
        ],
      );
      expect(kinds(result)['rests-on-other-artifact'], isNonZero);
    });

    test('a covered cell whose file no run cell loads is not covered', () {
      final Model model = parseModel(smallModel(
        extra: '''
    independent:
      - { factors: [a, b], why: x }
      - { factors: [a, c], why: y }
    artifacts: { file: tool/artifacts.txt, value: file, at: { a: arch } }''',
        rows: <String>[smallRow('a1', 'b1', 'c1')],
      ));
      final WorldReport result = judge(
        model.worlds.single,
        deriveRows(model).rows,
        'known item',
        artifacts: <Map<String, String>>[
          <String, String>{'arch': 'a1', 'file': 'f1.bin'},
          <String, String>{'arch': 'a2', 'file': 'f2.bin'},
        ],
      );
      expect(verdictOf(result, 'w/t/a1/b1/c1').verdict, Verdict.tested);
      expect(verdictOf(result, 'w/t/a2/b1/c1').verdict, isNot(Verdict.covered));
    });

    test('the artifact report names the rows that load each file, or the gap', () {
      final Model model = parseModel(smallModel(
        extra: '''
    artifacts: { file: tool/artifacts.txt, value: file, at: { a: arch } }
    verdicts:
      - { at: { a: a2 }, verdict: todo, why: two, roadmap: known item }''',
        rows: <String>[smallRow('a1', 'b1', 'c1')],
      ));
      final WorldReport result = judge(
        model.worlds.single,
        deriveRows(model).rows,
        'known item',
        artifacts: <Map<String, String>>[
          <String, String>{'arch': 'a1', 'file': 'f1.bin'},
          <String, String>{'arch': 'a2', 'file': 'f2.bin'},
        ],
      );
      final ArtifactReport loaded = result.artifacts.firstWhere((ArtifactReport a) => a.file == 'f1.bin');
      expect(loaded.rows, isNotEmpty);
      expect(loaded.cells, 4);
      final ArtifactReport gap = result.artifacts.firstWhere((ArtifactReport a) => a.file == 'f2.bin');
      expect(gap.rows, isEmpty);
      expect(gap.roadmap, 'known item');
    });

    test('an independent claim lists the cells it turns covered', () {
      final Model model = parseModel(smallModel(
        extra: '''
    independent:
      - { factors: [a, b], why: x }''',
        rows: <String>[smallRow('a1', 'b1', 'c1'), smallRow('a2', 'b2', 'c1')],
      ));
      final WorldReport result = judge(model.worlds.single, deriveRows(model).rows, 'known item');
      expect(result.independents, hasLength(1));
      expect(result.independents.single.factors, <String>{'a', 'b'});
      expect(result.independents.single.cells, contains('w/t/a1/b2/c1'));
      expect(verdictOf(result, 'w/t/a1/b2/c1').verdict, Verdict.covered);
    });

    test('a range the model and an argued cell share is checked once and printed once', () {
      final Model model = parseModel('''
roadmap: road.md
runners:
  m1: { title: here, at: { where: here } }
checks:
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
ranges:
  l: { stated: "1", arch: x, source: "https://example.org/l" }
  m: { stated: "2", arch: x, source: "https://example.org/m" }
worlds:
  w:
    factors:
      check: { from: check }
      a: { arg: A, values: [a1, a2] }
      b:
        range: { by: a, of: { a1: l, a2: m } }
        values:
          b1: {}
          b2: {}
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: one, rests_on: { a: a2 } }
      - { at: { a: a2 }, verdict: todo, why: two, roadmap: known item }
rows: []
''');
      final WorldReport result = judge(
        model.worlds.single,
        deriveRows(model).rows,
        'known item',
      );
      final Set<String> ranges = rangesToCheck(model, <WorldReport>[result]);
      expect(ranges, <String>{'l', 'm'});
      final List<String> checked = <String>[];
      final List<Problem> printed = checkRanges(
        <String>[...ranges, ...ranges],
        (String range) {
          checked.add(range);
          return <Problem>[Problem('call-above-floor', 'calls of $range')];
        },
      );
      expect(checked, <String>['l', 'm']);
      expect(printed.map((Problem p) => p.message), <String>['calls of l', 'calls of m']);
    });

    test('argued-no-rests-on, once per rule', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: one }
      - { at: { a: a2 }, verdict: argued, why: two }''');
      expect(kinds(result), <String, int>{'argued-no-rests-on': 2});
      expect(result.problems.first.message, contains('verdicts[0]'));
    });

    test('todo-no-roadmap, once per rule', () {
      const String extra = '''
    verdicts:
      - { at: { a: [a1, a2] }, verdict: todo, why: soon, roadmap: Missing item }''';
      expect(kinds(report(extra, roadmap: 'some other text')),
          <String, int>{'todo-no-roadmap': 1});
      expect(kinds(report(extra, roadmap: null)),
          <String, int>{'todo-no-roadmap': 1});
      expect(kinds(report(extra, roadmap: 'the Missing item here')), isEmpty);
    });

    test('group problems reach the report', () {
      final WorldReport result = report('''
    all_combinations:
      - [a, b]
$allArgued''', rows: <String>[smallRow('a1', 'b1', 'c1')]);
      expect(kinds(result), <String, int>{'group-not-run': 3});
    });

    test('a clean world has no problem', () {
      final WorldReport result = report(allArgued);
      expect(result.problems, isEmpty);
      expect(counts(result), <Verdict?, int>{Verdict.todo: 8});
    });
  });
}
