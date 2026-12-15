@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/generate.dart';
import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/markdown.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

Lock lockOf(Model model) => buildLock(model, const <String, Map<String, String>>{}, 'ref');

String modelWithRanges(String ranges, {String rest = ''}) =>
    'lock: tool/support.lock.json\nranges:\n$ranges\n${rest.isEmpty ? smallModel() : rest}';

void expectMessage(String yaml, String message) {
  expect(
    () => parseModel(yaml),
    throwsA(isA<FormatException>()
        .having((FormatException e) => e.message, 'message', message)),
  );
}

/// A web world whose browser factor asks `true` and whose version factor
/// asks a build of the same key by the browser.
const String browserFactors = '''
      browser:
        arg: BROWSER
        values:
          chrome:  { capabilities: { chrome: true } }
          firefox: { capabilities: { firefox: true } }
      version:
        arg: BROWSER_VERSION
        range: { by: browser, of: { chrome: c, firefox: f } }
        values:
          newest: {}
          floor:
            capabilities:
              by: browser
              of:
                chrome:  { chrome: "{floor}" }
                firefox: { firefox: "{floor}" }''';

const String browserRanges = '''
ranges:
  c: { tracks: bcd/chrome, floor: "115", why: "the oldest Chrome for Testing build" }
  f: { tracks: bcd/firefox, floor: "126", why: "the oldest Firefox the harness installs" }
''';

String browserModel({String factors = browserFactors, List<String>? rows}) =>
    'lock: support.lock.json\n$browserRanges${smallModel(factors: factors, rows: rows ?? <String>[
          '{ cell: w/t/chrome/floor, runner: m1, timeout_minutes: 5 }',
          '{ cell: w/t/firefox/floor, runner: m1, timeout_minutes: 5 }',
        ])}';

void main() {
  group('the computed form of a range', () {
    test('has tracks, and perhaps arch, floor and why', () {
      final Model model = parseModel(modelWithRanges('''
  a: { tracks: bcd/chrome }
  b: { tracks: bcd/firefox, arch: "JavaScript, WebAssembly" }
  c: { tracks: native/android, floor: 80.5, why: reason }'''));
      expect(model.ranges['a']!.computed, isTrue);
      expect(model.ranges['a']!.arch, '');
      expect(model.ranges['a']!.floor, isNull);
      expect(model.ranges['b']!.arch, 'JavaScript, WebAssembly');
      expect(model.ranges['c']!.floor, '80.5');
      expect(model.ranges['c']!.why, 'reason');
    });

    test('extraCalls tracks', () {
      expectMessage(modelWithRanges('  a: { arch: x }'), 'ranges.a.tracks: is missing');
    });

    test('takes floor and why together', () {
      expectMessage(modelWithRanges('  a: { tracks: bcd/chrome, floor: "80" }'),
          'ranges.a.why: is missing');
      expectMessage(modelWithRanges('  a: { tracks: bcd/chrome, why: w }'),
          'ranges.a.floor: is missing');
    });

    test('refuses an empty why, a floor that is no number and a template in arch', () {
      expectMessage(modelWithRanges('  a: { tracks: bcd/chrome, floor: "80", why: "" }'),
          'ranges.a.why: is empty');
      expectMessage(modelWithRanges('  a: { tracks: bcd/chrome, floor: "x", why: w }'),
          'ranges.a.floor: "x" is not a dotted number');
      expectMessage(modelWithRanges('  a: { tracks: bcd/chrome, arch: "{floor}" }'),
          'ranges.a.arch: a template needs a range on the factor');
    });

    test('refuses any other key', () {
      expectMessage(modelWithRanges('  a: { tracks: bcd/chrome, newest: "3" }'),
          'ranges.a.newest: is not a known key');
    });

    test('a flutter or stated range has no floor key', () {
      expectMessage(modelWithRanges('  a: { flutter: Chrome, floor: "80" }'),
          'ranges.a.floor: is not a known key');
      expectMessage(
          modelWithRanges('  a: { stated: "1", arch: x, source: s, floor: "80" }'),
          'ranges.a.floor: is not a known key');
    });

    test('a stated range without a phrase is still missing it', () {
      expectMessage(modelWithRanges('  a: { source: s, tracks: bcd/chrome }'),
          'ranges.a.stated: is missing');
    });

    test('builds a lock range with no phrase and the model arch', () {
      final Model model = parseModel(modelWithRanges(
          '  a: { tracks: bcd/chrome, arch: "JavaScript" }'));
      final RangeFacts facts =
          buildLock(model, const <String, Map<String, String>>{}, 'ref').ranges['a']!;
      expect(facts.phrase, '');
      expect(facts.arch, 'JavaScript');
      expect(facts.floor, isNull);
      expect(facts.newest, isNull);
    });
  });

  group('Latest N', () {
    test('a phrase of it names no floor', () {
      expect(
        () => parsePhrase('Latest 2'),
        throwsA(isA<FormatException>().having(
            (FormatException e) => e.message,
            'message',
            '"Latest 2": names no floor; give the range no card, only tracks, and its calls decide the floor')),
      );
    });

    test('a stated range with it is a bad-phrase', () {
      final Model model = parseModel(modelWithRanges(
          '  a: { stated: "Latest 2", arch: x, source: s }'));
      expect(
        () => buildLock(model, const <String, Map<String, String>>{}, 'ref'),
        throwsA(isA<LockProblem>()
            .having((LockProblem e) => e.problem.kind, 'kind', 'bad-phrase')),
      );
    });

    test('a card with it is a bad-phrase', () {
      final Model model =
          parseModel(modelWithRanges('  a: { flutter: Chrome }'));
      expect(
        () => buildLock(model, const <String, Map<String, String>>{
              'Chrome': <String, String>{'supported': '[Latest 2](https://x.org)'},
            }, 'ref'),
        throwsA(isA<LockProblem>()
            .having((LockProblem e) => e.problem.kind, 'kind', 'bad-phrase')),
      );
    });
  });

  group('the readme block and the document of a computed range', () {
    const String top = '''
ranges:
  c: { tracks: bcd/chrome, arch: "JavaScript", floor: "126", why: "the oldest build the harness installs" }
claims:
  - { target: Chrome, range: c }
''';

    test('the block has three columns and says the floor and newer', () {
      final Model model = parseModel('$top${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}');
      final Generated generated = generateBlocks(model, const <RunRow>[], lockOf(model));
      expect(generated.blocks['readme'], '''
| Target | Architectures | Supported versions |
|---|---|---|
| Chrome | JavaScript | 126 and newer |
''');
    });

    test('the document has no column May also run from, and names the source', () {
      final Model model = parseModel('$top${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}');
      final Lock lock = lockOf(model);
      final String doc = renderDoc(model, lock, deriveRows(model, lock).rows, const <WorldReport>[], const <Problem>[]);
      expect(doc, contains('| Target | Architectures | Supported | Floor | Newest | Source |'));
      expect(doc, isNot(contains('May also run from')));
      expect(
          doc,
          contains("| Chrome | JavaScript | 126 and newer | 126 |  | the package's own calls; "
              'raised to 126: the oldest build the harness installs |'));
    });
  });

  group('capabilities chosen by another factor', () {
    test('a value is read with its by and of', () {
      final Model model = parseModel(browserModel());
      final FactorValue floor = model.worlds.single.factors
          .firstWhere((Factor f) => f.name == 'version')
          .valueNamed('floor');
      expect(floor.capabilitiesBy, 'browser');
      expect(floor.capabilitiesOf['firefox'], <String, String>{'firefox': '{floor}'});
      expect(floor.capabilities, isEmpty);
    });

    test('a plain map of row keys stays valid', () {
      expect(
        () => parseModel(browserModel(
            factors: browserFactors.replaceFirst('newest: {}', 'newest: { capabilities: { k: v } }'))),
        returnsNormally,
      );
    });

    test('of must name exactly the values of by', () {
      expectMessage(
        browserModel(
            factors: browserFactors.replaceFirst(
                '                firefox: { firefox: "{floor}" }', '')),
        'worlds.w.factors.version.values.floor.capabilities.of: must name exactly the values of "browser"',
      );
    });

    test('by names a factor of the world', () {
      expectMessage(
        browserModel(factors: browserFactors.replaceFirst('by: browser\n', 'by: nothing\n')),
        'worlds.w.factors.version.values.floor.capabilities.by: the world has no other factor "nothing"',
      );
    });

    test('by is not the factor itself nor the check factor', () {
      expectMessage(
        browserModel(factors: browserFactors.replaceFirst('by: browser\n', 'by: version\n')),
        'worlds.w.factors.version.values.floor.capabilities.by: the world has no other factor "version"',
      );
      expectMessage(
        browserModel(factors: browserFactors.replaceFirst('by: browser\n', 'by: check\n')),
        'worlds.w.factors.version.values.floor.capabilities.by: may not be the from: check factor "check"',
      );
    });

    test('an inner map may be empty', () {
      expect(
        () => parseModel(browserModel(
            factors: browserFactors.replaceFirst('firefox: { firefox: "{floor}" }', 'firefox: {}'))),
        returnsNormally,
      );
    });

    test('a template needs a range on the factor', () {
      expectMessage(
        browserModel(factors: browserFactors.replaceFirst(
            '        range: { by: browser, of: { chrome: c, firefox: f } }\n', '')),
        'worlds.w.factors.version.values.floor.capabilities.of.chrome.chrome: a template needs a range on the factor',
      );
    });
  });

  group('a specific text refines true', () {
    test('equal texts are one, true gives way, two texts conflict', () {
      expect(refineCapability(null, '115'), '115');
      expect(refineCapability('115', '115'), '115');
      expect(refineCapability('true', '115'), '115');
      expect(refineCapability('115', 'true'), '115');
      expect(refineCapability('115', '126'), isNull);
      expect(refineCapability('false', 'true'), isNull);
      expect(refineCapability('true', 'false'), isNull);
      expect(refineCapability('false', '115'), isNull);
      expect(refineCapability('115', 'false'), isNull);
    });

    test('the floor row of Chrome asks for build 115 under one key', () {
      final Model model = parseModel(browserModel());
      final Derived derived = deriveRows(model, lockOf(model));
      expect(derived.problems, isEmpty);
      expect(derived.rows[0].capabilities, <String, String>{'chrome': '115'});
      expect(derived.rows[1].capabilities, <String, String>{'firefox': '126'});
    });

    test('the newest row keeps true', () {
      final Model model = parseModel(browserModel(rows: <String>[
        '{ cell: w/t/chrome/newest, runner: m1, timeout_minutes: 5 }',
        '{ cell: w/t/firefox/newest, runner: m1, timeout_minutes: 5 }',
      ]));
      final Derived derived = deriveRows(model, lockOf(model));
      expect(derived.rows[0].capabilities, <String, String>{'chrome': 'true'});
    });

    test('two texts that are not true stay a capability-conflict', () {
      final Model model = parseModel(browserModel(
        factors: browserFactors.replaceFirst(
            'chrome:  { capabilities: { chrome: true } }',
            'chrome:  { capabilities: { chrome: "100" } }'),
      ));
      final Derived derived = deriveRows(model, lockOf(model));
      expect(derived.problems.map((Problem p) => p.kind), <String>['capability-conflict']);
      expect(derived.problems.single.message, contains('chrome is "100" and "115"'));
    });

    test('the matrix line carries the build; the fast block keeps its base cell', () {
      final Model model = parseModel(browserModel());
      final Lock lock = lockOf(model);
      final Generated generated =
          generateBlocks(model, deriveRows(model, lock).rows, lock);
      expect(generated.problems, isEmpty);
      expect(generated.blocks['rows'],
          contains('make: t, args: "BROWSER_VERSION=floor", chrome: "115", timeout_minutes: 5'));
      expect(generated.blocks['fast'], contains('make: t, chrome: true, timeout_minutes: 5'));
    });

    test('cell prints the build', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_matrix_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/support.yaml').writeAsStringSync(browserModel());
      File('${dir.path}/cards.md').writeAsStringSync('');
      File('$fixtureDir/bcd.json').copySync('${dir.path}/bcd.json');
      final String script = File('bin/support_matrix.dart').absolute.path;
      final ProcessResult locked = Process.runSync(
        Platform.resolvedExecutable,
        <String>[
          script, 'lock', '--model', 'support.yaml', '--flutter', 'cards.md',
          '--flutter-ref', 'abc', '--bcd', 'bcd.json',
        ],
        workingDirectory: dir.path,
      );
      expect(locked.exitCode, 0, reason: '${locked.stderr}');
      final ProcessResult result = Process.runSync(
        Platform.resolvedExecutable,
        <String>[script, 'cell', '--model', 'support.yaml', 'w/t/chrome/floor'],
        workingDirectory: dir.path,
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
          '${result.stdout}'.split('\n'),
          contains('capabilities: chrome: 115'));
    });
  });
}
