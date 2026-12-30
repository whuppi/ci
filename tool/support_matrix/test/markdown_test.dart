import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/generate.dart';
import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/markdown.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/releases.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'package:support_matrix/src/verdict.dart';
import 'helpers.dart';

/// Expects that parsing [yaml] throws a [FormatException] that starts with
/// [path].
void expectPath(String yaml, String path) {
  expect(
    () => parseModel(yaml),
    throwsA(
      isA<FormatException>().having(
        (FormatException e) => e.message,
        'message',
        startsWith(path),
      ),
    ),
    reason: 'path $path',
  );
}

/// The document the way the `doc` command derives it.
String docOf(Model model, Lock? lock, [String? roadmap]) {
  final Derived derived = deriveRows(model, lock);
  final Generated generated = generateBlocks(
      model, derived.rows, lock, null, '', systemReleasesOfTool('.'));
  final List<WorldReport> reports = <WorldReport>[
    for (final World world in model.worlds) judge(world, derived.rows, roadmap),
  ];
  return renderDoc(model, lock, derived.rows, reports, <Problem>[
    ...derived.problems,
    ...unrunExceptions(model, derived.rows),
    ...generated.problems,
    ...checkCalls(model, lock, const <SourceFile>[], ranges: rangesToCheck(model, reports)),
    for (final WorldReport report in reports) ...report.problems,
  ], systemReleases: systemReleasesOfTool('.'));
}

/// The document of the fixtures.
String fixtureDoc() =>
    docOf(fixtureModel(), fixtureLock(), fixtureRoadmap());

/// A small model that has a document, with the world's `view` and more world
/// keys in [extra].
String docModel({
  String extra = '    view: [a]',
  String factors = '''
      a: { arg: A, values: [a1, a2] }
      b: { arg: B, values: [b1, b2] }
      c: { arg: C, values: [c1, c2] }''',
  String checks = '  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }',
  String top = '',
}) =>
    'doc: d.md\n$top${smallModel(extra: extra, factors: factors, checks: checks)}';

void main() {
  group('the document', () {
    test('on the fixtures equals the golden document, byte for byte', () {
      expect(fixtureDoc(), fixture('golden/SUPPORT.md'));
      expect(fixtureDoc(), contains('| Cell | Verdict | From |'));
    });

    test('for every rule, the count in its line is the number of its cell lines', () {
      final String doc = fixtureDoc();
      final List<String> worlds = doc.split('\n## World: ').skip(1).toList();
      expect(worlds, hasLength(3));
      int checked = 0;
      for (final String world in worlds) {
        final List<String> lines = world.split('\n');
        final int rulesAt = lines.indexOf('### Rules for what does not run');
        for (final String line in lines.skip(rulesAt + 4)) {
          final RegExpMatch? rule = RegExp(r'^\| (\d+) \| .* \| (\d+) \|$').firstMatch(line);
          if (rule == null) {
            break;
          }
          final int cells = lines
              .where((String l) =>
                  RegExp(r'^\| `[^`]+` \| .* \| rule ' '${rule.group(1)}' r' \|$')
                      .hasMatch(l))
              .length;
          expect(cells, int.parse(rule.group(2)!), reason: 'rule ${rule.group(1)}');
          checked++;
        }
      }
      expect(checked, 7);
    });

    test('a rule\'s why is escaped for a table', () {
      final Model model = parseModel(docModel(
        extra: '''
    view: [a]
    verdicts:
      - { at: { a: [a1, a2] }, verdict: argued, why: "a <b> & c | d" }''',
      ));
      final String doc = docOf(model, null);
      expect(doc, contains('a &lt;b&gt; &amp; c \\| d'));
      expect(doc, isNot(contains('a <b>')));
    });

    test('an argued rule names the rests_on key, the key the model reads', () {
      final Model model = parseModel(docModel(
        extra: '''
    view: [a]
    verdicts:
      - { at: { a: [a1, a2] }, verdict: argued, why: x, rests_on: { a: a1 } }''',
      ));
      final String doc = docOf(model, null);
      expect(doc, contains('is argued by its `rests_on` cell'));
      expect(doc, isNot(contains('`by` cell')));
    });

    test('a column title with {floor} takes the model floor of a computed range', () {
      final Model model = parseModel(docModel(
        top: '''
ranges:
  l: { tracks: bcd/chrome, floor: "80", why: "the oldest build we run" }
''',
        factors: '''
      a: { arg: A, values: [a1, a2] }
      b:
        range: l
        values:
          b1: {}
          b2: { title: "v{floor}" }''',
      ));
      final Lock lock = buildLock(model, const <String, Map<String, String>>{}, 'ref');
      expect(docOf(model, lock), contains('| a | normal | v80 |'));
    });

    test('a model with no problems prints None. and has no versions table', () {
      final Model model = parseModel(docModel(
        extra: '''
    view: [a]
    verdicts:
      - { at: { a: [a1, a2] }, verdict: upstream, why: fine }''',
      ).replaceFirst('rows: []', 'rows:\n  - ${smallRow('a1', 'b1', 'c1')}'));
      final String doc = docOf(model, null);
      expect(doc, contains('## Problems\n\nNone.\n\n'));
      expect(doc, isNot(contains('## Supported versions')));
      expect(doc, contains('### Rules for what does not run'));
    });

    test('the versions table shows where each range comes from', () {
      final Model model = parseModel(docModel(
        top: '''
ranges:
  dart: { stated: "15, 26", arch: x, source: "https://example.org/dart (a)" }
  droid: { flutter: Android }
claims:
  - { target: "Dart tool", range: dart }
  - { target: Android, range: droid }
''',
      ));
      final Lock lock = buildLock(
        model,
        const <String, Map<String, String>>{
          'Android': <String, String>{'supported': '24 to 37', 'arch': 'Arm64'},
        },
        'abc123',
      );
      final String doc = docOf(model, lock);
      expect(
          doc,
          contains('| Target | Architectures | Oldest | Newest | Source |'));
      expect(doc, isNot(contains('May also run from')));
      expect(doc,
          contains('| [Dart tool](https://example.org/dart%20%28a%29) |'));
      expect(doc, contains("| Flutter's file at `abc123` |"));
    });

    test('the fixtures list problems, versions, rules and exclusions', () {
      final String doc = fixtureDoc();
      expect(doc, contains('## Supported versions'));
      expect('### Rules for what does not run'.allMatches(doc), hasLength(3));
      expect('### Cannot exist'.allMatches(doc), hasLength(2));
    });

    test('a world without rules has no rules heading', () {
      final String doc = docOf(parseModel(docModel()), null);
      expect(doc, isNot(contains('### Rules for what does not run')));
      expect(doc, contains('### Rows that run'));
    });

    test('an exclusion derived from a check\'s at is not listed, a stated one is', () {
      const String checks =
          '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, at: { a: a1 } }';
      final String derivedOnly =
          docOf(parseModel(docModel(checks: checks)), null);
      expect(derivedOnly, isNot(contains('### Cannot exist')));

      final String stated = docOf(
        parseModel(docModel(
          checks: checks,
          extra: '''
    view: [a]
    never:
      - { at: { check: t, a: a2 }, why: t runs only at a=a1 }''',
        )),
        null,
      );
      expect(stated, contains('### Cannot exist'));
      expect('t runs only at a=a1'.allMatches(stated), hasLength(1));
    });
  });

  group('view', () {
    test('a view names factors of the world, once each, never the check factor', () {
      expectPath(docModel(extra: '    view: []'), 'worlds.w.view');
      expectPath(docModel(extra: '    view: [check]'), 'worlds.w.view');
      expectPath(docModel(extra: '    view: [zz]'), 'worlds.w.view');
      expectPath(docModel(extra: '    view: [a, a]'), 'worlds.w.view');
      expectPath(docModel(extra: '    view: a'), 'worlds.w.view');
    });

    test('without a view it is the factors from the runner, in factor order', () {
      final Model model = parseModel(smallModel(factors: '''
      a: { arg: A, values: [a1, a2] }
      where: { from: runner, values: [here] }
      host: { from: runner, values: [here] }'''));
      expect(model.worlds.single.view, <String>['where', 'host']);
    });

    test('a world with none of them and no view fails only when there is a doc', () {
      expect(parseModel(smallModel()).worlds.single.view, isEmpty);
      expectPath('doc: d.md\n${smallModel()}', 'worlds.w.view');
    });

    test('a view row with no existing cell is left out of the grid', () {
      final String doc = docOf(
        parseModel(docModel(extra: '''
    view: [a, b]
    never:
      - { at: { a: a2, b: b2 }, why: nope }''')),
        null,
      );
      expect(doc, contains('| a / b | normal | c2 |\n|---|---|---|\n'));
      expect(doc, contains('| a1 / b1 | '));
      expect(doc, contains('| a2 / b1 | '));
      expect(doc, isNot(contains('| a2 / b2 | ')));
    });
  });

  group('column headers', () {
    const String ranges = '''
ranges:
  r1: { stated: "1 to 3", arch: "x64", source: "https://x.test" }
''';
    const String factors = '''
      a: { arg: A, values: [a1, a2] }
      v1: { arg: V1, range: r1, values: { lo: {}, hi: { title: "V {newest}" } } }
      v2:
        arg: V2
        range: { by: a, of: { a1: r1, a2: r1 } }
        values: { lo: {}, hi: { title: "W {newest}" } }''';

    test('a template is filled for a named range, and is the name for a range chosen by a factor', () {
      final Model model = parseModel(docModel(top: ranges, factors: factors));
      final Lock lock = buildLock(model, const <String, Map<String, String>>{}, 'ref');
      final String doc = docOf(model, lock);
      expect(doc, contains('| a | normal | V 3 | hi |\n'));
    });
  });
}
