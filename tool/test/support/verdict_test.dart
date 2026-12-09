import 'package:test/test.dart';

import '../../support/src/model.dart';
import '../../support/src/rows.dart';
import '../../support/src/types.dart';
import '../../support/src/verdict.dart';
import 'helpers.dart';

String row(String name, String a, String b, String c) =>
    '{ name: $name, runner: m1, make: t, args: "A=$a B=$b C=$c" }';

final List<String> threeRows = <String>[
  row('r1', 'a1', 'b1', 'c1'),
  row('r2', 'a1', 'b2', 'c2'),
  row('r3', 'a2', 'b1', 'c2'),
];

WorldReport report(
  String extra, {
  List<String> rows = const <String>[],
  String? roadmap = 'known item',
}) {
  final Model model = parseModel(smallModel(extra: extra));
  return judge(
      model, model.worlds.single, parseRows(smallWorkflow(rows)), roadmap);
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
    final Model model = fixtureModel();
    final List<Row> rows = fixtureRows();
    final String roadmap = fixtureRoadmap();

    test('web: the oracle counts and rule use', () {
      final WorldReport web = judge(model, fixtureWorld('web'), rows, roadmap);
      expect(web.combinations, 480);
      expect(web.verdicts, hasLength(384));
      expect(counts(web), <Proof?, int>{
        Proof.run: 7,
        Proof.argued: 64,
        Proof.todo: 313,
      });
      final List<int> use = List<int>.filled(6, 0);
      for (final Verdict verdict in web.verdicts) {
        final int? rule = verdict.rule;
        if (rule != null) {
          use[rule]++;
        }
      }
      expect(use, <int>[64, 160, 48, 56, 42, 7]);
      expect(web.problems, isEmpty);
    });

    test('web: a run verdict names its rows', () {
      final WorldReport web = judge(model, fixtureWorld('web'), rows, roadmap);
      final Verdict run =
          verdictOf(web, 'web/safari/macos/newest/normal/js/window');
      expect(run.proof, Proof.run);
      expect(run.rows, <String>['pkg: Web Safari (macos-arm64)']);
    });

    test('web: an argued cell points at the cell it rests on', () {
      final WorldReport web = judge(model, fixtureWorld('web'), rows, roadmap);
      final Verdict argued =
          verdictOf(web, 'web/chrome/iphone/newest/normal/js/window');
      expect(argued.proof, Proof.argued);
      expect(argued.rule, 0);
      expect(argued.by, 'web/safari/macos/newest/normal/js/window');
    });

    test('native: three runs and 53 cells without a verdict', () {
      final WorldReport native =
          judge(model, fixtureWorld('native'), rows, roadmap);
      expect(native.combinations, 90);
      expect(counts(native), <Proof?, int>{Proof.run: 3, null: 53});
      expect(kinds(native), <String, int>{'no-verdict': 53});
    });
  });

  group('verdicts', () {
    test('independent turns an uncovered cell into a covered one', () {
      final WorldReport plain = report(allArgued, rows: threeRows);
      expect(verdictOf(plain, 'w/a1/b2/c1').proof, Proof.argued);
      final WorldReport bare = report('', rows: threeRows);
      expect(verdictOf(bare, 'w/a1/b2/c1').proof, isNull);
      final WorldReport free = report('''
    independent:
      - { factors: [b, c], why: no link }''', rows: threeRows);
      expect(verdictOf(free, 'w/a1/b2/c1').proof, Proof.covered);
      expect(verdictOf(free, 'w/a2/b2/c2').proof, isNull);
      expect(kinds(bare)['no-verdict'], 4);
      expect(kinds(free)['no-verdict'], 3);
    });

    test('a run cell is never given a rule verdict', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, proof: argued, why: fine }''', rows: threeRows);
      expect(verdictOf(result, 'w/a1/b1/c1').proof, Proof.run);
      expect(verdictOf(result, 'w/a1/b1/c1').rule, isNull);
    });

    test('the first rule that holds wins', () {
      final WorldReport result = report('''
    verdicts:
      - { at: { a: a1 }, proof: argued, why: one }
      - { at: { a: a1 }, proof: upstream, why: two }
      - { at: { a: a2 }, proof: impossible, why: three }''');
      expect(verdictOf(result, 'w/a1/b1/c1').rule, 0);
      expect(verdictOf(result, 'w/a2/b1/c1').proof, Proof.impossible);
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

    test('row problems and group problems reach the report', () {
      final WorldReport result = report('''
    groups:
      - [a, b]
$allArgued''', rows: <String>[
        row('r1', 'a9', 'b1', 'c1'),
        row('r2', 'a1', 'b1', 'c1'),
      ]);
      expect(kinds(result), <String, int>{
        'bad-value': 1,
        'group-not-run': 3,
      });
    });

    test('a clean world has no problem', () {
      final WorldReport result = report(allArgued);
      expect(result.problems, isEmpty);
      expect(counts(result), <Proof?, int>{Proof.argued: 8});
    });
  });
}
