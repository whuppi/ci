import 'package:test/test.dart';

import '../../support/src/generate.dart';
import '../../support/src/lock.dart';
import '../../support/src/model.dart';
import '../../support/src/page.dart';
import '../../support/src/rows.dart';
import '../../support/src/types.dart';
import '../../support/src/verdict.dart';
import 'helpers.dart';

/// The page the way the `page` command derives it.
String pageOf(Model model, Lock? lock, String? roadmap) {
  final Derived derived = deriveRows(model, lock);
  final Generated generated = generateBlocks(model, derived.rows, lock);
  final List<WorldReport> reports = <WorldReport>[
    for (final World world in model.worlds) judge(world, derived.rows, roadmap),
  ];
  return renderPage(model, lock, derived.rows, reports, <Problem>[
    ...derived.problems,
    ...generated.problems,
    for (final WorldReport report in reports) ...report.problems,
  ]);
}

String fixturePage() =>
    pageOf(fixtureModel(), fixtureLock(), fixtureRoadmap());

void main() {
  group('the page', () {
    test('on the fixtures equals the golden page, byte for byte', () {
      expect(fixturePage(), fixture('golden/page.html'));
    });

    test('escapes every text that comes from the model', () {
      final Model model = parseModel(smallModel(
        checks: '  t: { kind: pkg, label: "T & U", world: w, timeout: 5 }',
        extra: r'''
    verdicts:
      - { at: { a: [a1, a2] }, proof: argued, why: "a <b> & \"c\" 'd'" }''',
        rows: <String>[smallRow('a1', 'b1', 'c1')],
      ));
      final String page = pageOf(model, null, null);
      expect(page, contains('a &lt;b&gt; &amp; &quot;c&quot; &#x27;d&#x27;'));
      expect(page, contains('pkg: T &amp; U (here)'));
      expect(page, isNot(contains('<b>')));
      expect(page, isNot(contains('T & U')));
    });

    test('says None when there is no problem and leaves empty sections out', () {
      final Model model = parseModel(smallModel());
      final String page = renderPage(model, null, const <RunRow>[],
          <WorldReport>[WorldReport(model.worlds.single, 0, const <Verdict>[], const <Problem>[])],
          const <Problem>[]);
      expect(page, contains('<p>None.</p>'));
      expect(page, isNot(contains('<h2>Ranges</h2>')));
      expect(page, isNot(contains('<h3>Rules</h3>')));
      expect(page, isNot(contains('<h3>Cannot exist</h3>')));
    });

    test('the fixtures have a Ranges section and every world its headings', () {
      final String page = fixturePage();
      expect(page, contains('<h2>Ranges</h2>'));
      expect('<h3>Rules</h3>'.allMatches(page), hasLength(3));
      expect('<h3>Cannot exist</h3>'.allMatches(page), hasLength(2));
    });

    test('the count beside each rule equals the cells that name it', () {
      final List<String> sections = fixturePage().split('<h2>World: ').skip(1).toList();
      expect(sections, hasLength(3));
      int rules = 0;
      for (final String section in sections) {
        final Iterable<RegExpMatch> rows = RegExp(
          r'<tr><td>(\d+)</td><td><code>[^<]*</code></td><td class="v-\w+">\w+</td><td>.*?</td><td class="count">(\d+)</td></tr>',
        ).allMatches(section);
        for (final RegExpMatch row in rows) {
          final int cells = '<td>rule ${row.group(1)}: '.allMatches(section).length;
          expect(int.parse(row.group(2)!), cells, reason: 'rule ${row.group(1)}');
          rules++;
        }
      }
      expect(rules, 7);
    });
  });
}
