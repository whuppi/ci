import 'package:test/test.dart';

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

Map<Proof?, int> counts(WorldReport report) {
  final Map<Proof?, int> out = <Proof?, int>{};
  for (final Verdict verdict in report.verdicts) {
    out[verdict.proof] = (out[verdict.proof] ?? 0) + 1;
  }
  return out;
}

Verdict verdictOf(WorldReport report, String id) =>
    report.verdicts.firstWhere((Verdict v) => v.cell.id == id);

const String allArgued = '''
    verdicts:
      - { at: { a: [a1, a2] }, proof: argued, why: fine }''';

void main() {
  group('the fixtures', () {
    final List<RunRow> rows = fixtureRows();
    final String roadmap = fixtureRoadmap();

    test('web: the oracle counts and rule use', () {
      final WorldReport web = judge(fixtureWorld('web'), rows, roadmap);
      expect(web.combinations, 180);
      expect(web.verdicts, hasLength(144));
      expect(counts(web), <Proof?, int>{
        Proof.run: 7,
        Proof.covered: 1,
        Proof.argued: 24,
        Proof.todo: 110,
        null: 2,
      });
      final List<int> use = List<int>.filled(5, 0);
      for (final Verdict verdict in web.verdicts) {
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
      final Verdict run =
          verdictOf(web, 'web/test-web/safari/macos/newest/normal/js');
      expect(run.proof, Proof.run);
      expect(run.rows, <String>['pkg: Web Safari (macos-arm64)']);
    });

    test('web: an argued cell points at the cell it rests on', () {
      final WorldReport web = judge(fixtureWorld('web'), rows, roadmap);
      final Verdict argued =
          verdictOf(web, 'web/test-web/chrome/iphone/newest/normal/js');
      expect(argued.proof, Proof.argued);
      expect(argued.rule, 0);
      expect(argued.by, 'web/test-web/safari/macos/newest/normal/js');
    });

    test('native: six runs, sixty upstream and 102 cells without a verdict', () {
      final WorldReport native = judge(fixtureWorld('native'), rows, roadmap);
      expect(native.combinations, 270);
      expect(counts(native),
          <Proof?, int>{Proof.run: 6, Proof.upstream: 60, null: 102});
      expect(kinds(native), <String, int>{'no-verdict': 102, 'group-not-run': 10});
    });
  });

  group('verdicts', () {
    test('independent turns an uncovered cell into a covered one', () {
      final WorldReport plain = report(allArgued, rows: threeRows);
      expect(verdictOf(plain, 'w/t/a1/b2/c1').proof, Proof.argued);
      final WorldReport bare = report('', rows: threeRows);
      expect(verdictOf(bare, 'w/t/a1/b2/c1').proof, isNull);
      final WorldReport free = report('''
    independent:
      - { factors: [b, c], why: no link }''', rows: threeRows);
      expect(verdictOf(free, 'w/t/a1/b2/c1').proof, Proof.covered);
      expect(verdictOf(free, 'w/t/a2/b2/c2').proof, isNull);
      expect(kinds(bare)['no-verdict'], 4);
      expect(kinds(free)['no-verdict'], 3);
    });

    test('a run cell is never given a rule verdict', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, proof: argued, why: fine }''', rows: threeRows);
      expect(verdictOf(result, 'w/t/a1/b1/c1').proof, Proof.run);
      expect(verdictOf(result, 'w/t/a1/b1/c1').rule, isNull);
    });

    test('the first rule that holds wins', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, proof: argued, why: one }
      - { at: { a: a1 }, proof: upstream, why: two }
      - { at: { a: a2 }, proof: impossible, why: three }''');
      expect(verdictOf(result, 'w/t/a1/b1/c1').rule, 0);
      expect(verdictOf(result, 'w/t/a2/b1/c1').proof, Proof.impossible);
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
      - { at: { a: a1 }, proof: argued, why: one }
      - { at: { a: a1, b: b1 }, proof: argued, why: never reached }
      - { at: { a: a2 }, proof: argued, why: three }''');
      expect(kinds(result), <String, int>{'stale-rule': 1});
      expect(result.problems.single.message, contains('verdicts[1]'));
      expect(result.problems.single.message, contains('a=a1, b=b1'));
    });

    test('by-missing when the cell a rule rests on does not exist', () {
      final WorldReport result = report('''
    never:
      - { at: { a: a2, b: b2 }, why: gone }
    verdicts:
      - { at: { a: a1 }, proof: argued, why: one, by: { a: a2, b: b2 } }
      - { at: { a: a2 }, proof: argued, why: two }''');
      expect(kinds(result), <String, int>{'by-missing': 4});
    });

    test('by-unjudged when the cell a rule rests on has no verdict', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, proof: argued, why: one, by: { a: a2 } }''');
      expect(kinds(result)['by-unjudged'], 4);
      expect(kinds(result)['no-verdict'], 4);
    });

    test('by-unjudged when the cell a rule rests on rests on another', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, proof: argued, why: one, by: { c: c2 } }
      - { at: { a: a2 }, proof: argued, why: two }''');
      expect(kinds(result), <String, int>{'by-unjudged': 4});
    });

    test('a by cell that is run or judged without a by is fine', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, proof: argued, why: one, by: { a: a2 } }
      - { at: { a: a2 }, proof: argued, why: two }''');
      expect(result.problems, isEmpty);
    });

    test('todo-no-roadmap, once per rule', () {
      const String extra = '''
    verdicts:
      - { at: { a: [a1, a2] }, proof: todo, why: soon, roadmap: Missing item }''';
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
      expect(counts(result), <Proof?, int>{Proof.argued: 8});
    });
  });
}
