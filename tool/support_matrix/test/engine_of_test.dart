@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/generate.dart';
import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/markdown.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

final String script = File('bin/support_matrix.dart').absolute.path;

Map<String, Object?> release(String? engine, String? version) =>
    <String, Object?>{
      'engine': ?engine,
      'engine_version': ?version,
    };

/// Two browsers with releases and engines, and a Firefox nobody names.
Map<String, Object?> compatData() => <String, Object?>{
      '__meta': <String, Object?>{'version': '1.2.3'},
      'browsers': <String, Object?>{
        'chrome': <String, Object?>{
          'releases': <String, Object?>{
            '99': release('Blink', '99'),
            '100': release('Blink', '100'),
            '110': release('Blink', '110'),
            '130': release('Blink', '130'),
            '50': release(null, null),
            '51': release('Blink', null),
          },
        },
        'edge': <String, Object?>{
          'releases': <String, Object?>{
            '99': release('Blink', '99'),
            '98': release('Blink', '98'),
            '100': release('Blink', '100'),
            '101': release('Blink', '101'),
            '105.0': release('WebKit', '605.1'),
          },
        },
        'firefox': <String, Object?>{
          'releases': <String, Object?>{'100': release('Gecko', '100')},
        },
      },
    };

String modelOf({String edge = '100', String chrome = '100'}) => '''
lock: tool/support.lock.json
ranges:
  c: { tracks: bcd/chrome, arch: "JavaScript", floor: "$chrome", why: "the oldest build" }
  e: { tracks: bcd/edge, arch: "JavaScript", floor: "$edge", why: "the oldest build", engine_of: c }
  f: { tracks: bcd/firefox, arch: "JavaScript", floor: "100", why: "the oldest build" }
claims:
  - { target: Chrome, range: c }
  - { target: Edge, range: e }
  - { target: Firefox, range: f }
${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}''';

Lock lockFor(Model model) {
  final Lock base =
      buildLock(model, const <String, Map<String, String>>{}, 'ref');
  return Lock(base.flutterRef, base.cards, base.ranges,
      engines: engineReleases(compatData(), engineIds(model)));
}

List<Problem> problemsOf(String text) {
  final Model model = parseModel(text);
  return checkCalls(model, lockFor(model), const <SourceFile>[]);
}

void expectMessage(String yaml, String message) {
  expect(
    () => parseModel(yaml),
    throwsA(isA<FormatException>()
        .having((FormatException e) => e.message, 'message', message)),
  );
}

String withRanges(String ranges) =>
    'lock: tool/support.lock.json\nranges:\n$ranges\n${smallModel()}';

/// A temporary folder with the model [text], the compat data and an empty
/// card file.
Directory folder(String text) {
  final Directory dir = Directory.systemTemp.createTempSync('support_engine_');
  addTearDown(() => dir.deleteSync(recursive: true));
  File('${dir.path}/support.yaml').writeAsStringSync(text);
  File('${dir.path}/bcd.json').writeAsStringSync(jsonEncode(compatData()));
  File('${dir.path}/cards.md').writeAsStringSync('');
  return dir;
}

ProcessResult run(Directory dir, List<String> args) => Process.runSync(
      Platform.resolvedExecutable,
      <String>[script, ...args],
      workingDirectory: dir.path,
    );

ProcessResult lockIt(Directory dir, {bool bcd = true}) =>
    run(dir, <String>[
      'lock',
      '--model',
      'support.yaml',
      '--flutter',
      'cards.md',
      '--flutter-ref',
      'abc',
      if (bcd) ...<String>['--bcd', 'bcd.json'],
    ]);

List<String> staleLockLines(ProcessResult result) => <String>[
      for (final String l in '${result.stderr}'.split('\n'))
        if (l.startsWith('ERROR stale-lock: ')) l,
    ];

void main() {
  group('the engine_of key', () {
    test('names a computed range of bcd and is kept', () {
      final Model model = parseModel(modelOf());
      expect(model.ranges['e']!.engineOf, 'c');
      expect(model.ranges['c']!.engineOf, isNull);
    });

    test('refuses a range that does not exist', () {
      expectMessage(
          withRanges('''
  c: { tracks: bcd/chrome }
  e: { tracks: bcd/edge, engine_of: zz }'''),
          'ranges.e.engine_of: "zz" is not a range');
    });

    test('an argued swap of two ranges that name no engine is not engine-checked', () {
      final Model model = parseModel(modelOf());
      final List<Problem> found = <Problem>[];
      rangeEngineProblems(model, lockFor(model), 'c', 'f', found);
      expect(found, isEmpty);
    });

    test('a stated range names the engine its source states, and is checked against it', () {
      String statedOf({String engine = 'Blink', String version = '100'}) => modelOf()
          .replaceFirst('  c: {',
              '  s: { stated: "15.4 and newer", arch: x, source: "https://x.test", engine_of: c, engine: $engine, engine_version: "$version" }\n  c: {');
      final Model model = parseModel(statedOf());
      expect(model.ranges['s']!.engineOf, 'c');
      expect(model.ranges['s']!.engine, 'Blink');
      expect(model.ranges['s']!.engineVersion, '100');
      expect(problemsOf(statedOf()), isEmpty);
      expect(
          <String>[for (final Problem p in problemsOf(statedOf(version: '99'))) p.kind],
          contains('engine-below-rows'));
      expect(
          <String>[for (final Problem p in problemsOf(statedOf(engine: 'WebKit'))) p.kind],
          contains('engine-differs'));
    });

    test('a stated range takes engine and engine_version only with engine_of', () {
      expectMessage(
          withRanges('  s: { stated: "1", arch: x, source: "https://x.test", engine: Blink }'),
          'ranges.s: engine and engine_version need engine_of');
    });

    test('an engine_of pair whose engines differ still fails', () {
      final List<String> kinds = <String>[
        for (final Problem p in problemsOf(modelOf().replaceFirst('engine_of: c', 'engine_of: f'))) p.kind,
      ];
      expect(kinds, contains('engine-differs'));
    });

    test('refuses the range itself', () {
      expectMessage(withRanges('  e: { tracks: bcd/edge, engine_of: e }'),
          'ranges.e.engine_of: a range is not its own engine');
    });

    test('refuses a named range that is not computed', () {
      expectMessage(
          withRanges('''
  s: { stated: "1 and newer", arch: x, source: "https://x.test" }
  e: { tracks: bcd/edge, engine_of: s }'''),
          'ranges.e.engine_of: "s" is not a computed range that tracks bcd/...');
      expectMessage(
          withRanges('''
  s: { flutter: Card }
  e: { tracks: bcd/edge, engine_of: s }'''),
          'ranges.e.engine_of: "s" is not a computed range that tracks bcd/...');
    });

    test('refuses a named range that tracks native', () {
      expectMessage(
          withRanges('''
  n: { tracks: native/android }
  e: { tracks: bcd/edge, engine_of: n }'''),
          'ranges.e.engine_of: "n" is not a computed range that tracks bcd/...');
    });

    test('refuses a named range that has an engine_of itself', () {
      expectMessage(
          withRanges('''
  c: { tracks: bcd/chrome }
  e: { tracks: bcd/edge, engine_of: c }
  o: { tracks: bcd/opera, engine_of: e }'''),
          'ranges.o.engine_of: "e" has an engine_of itself; name the range it ends in');
    });

    test('refuses a stated range without its engine, a flutter range, and a native one, that has it', () {
      expectMessage(
          withRanges('''
  c: { tracks: bcd/chrome }
  s: { stated: "1 and newer", arch: x, source: "https://x.test", engine_of: c }'''),
          'ranges.s.engine: is missing');
      expectMessage(
          withRanges('''
  c: { tracks: bcd/chrome }
  s: { flutter: Card, engine_of: c }'''),
          'ranges.s.engine_of: is not a known key');
      expectMessage(
          withRanges('''
  c: { tracks: bcd/chrome }
  n: { tracks: native/android, engine_of: c }'''),
          'ranges.n.engine_of: only a range that tracks bcd/... has an engine in the compat data');
    });

    test('must be text', () {
      expectMessage(withRanges('  e: { tracks: bcd/edge, engine_of: 3 }'),
          'ranges.e.engine_of: must be text');
    });
  });

  group('the lock part engines', () {
    test('holds every release with both facts of the browsers needed', () {
      final Model model = parseModel(modelOf());
      expect(engineIds(model), <String>['chrome', 'edge']);
      final Map<String, Map<String, EngineRelease>> engines =
          engineReleases(compatData(), engineIds(model));
      expect(engines.keys, <String>['chrome', 'edge']);
      expect(engines['chrome']!.keys, <String>['100', '110', '130', '99']);
      expect(engines['edge']!['105.0']!.engine, 'WebKit');
      expect(engines['edge']!['105.0']!.version, '605.1');
    });

    test('is written only when a range needs it', () {
      final Model plain = parseModel('''
ranges:
  c: { tracks: bcd/chrome, floor: "100", why: w }
${smallModel()}''');
      expect(engineIds(plain), isEmpty);
      final String text = encodeLock(
          buildLock(plain, const <String, Map<String, String>>{}, 'ref'));
      expect(text, isNot(contains('engines')));
      expect(decodeLock(text).engines, isNull);
      final String withIt = encodeLock(lockFor(parseModel(modelOf())));
      expect(withIt, contains('"engines"'));
    });

    test('is stable: sorted keys, and written the same after a read', () {
      final String text = encodeLock(lockFor(parseModel(modelOf())));
      expect(encodeLock(decodeLock(text)), text);
      expect(text.indexOf('"chrome": {'), lessThan(text.indexOf('"edge": {')));
      final int first = text.indexOf('"100": {');
      expect(first, greaterThan(0));
      expect(first, lessThan(text.indexOf('"99": {')));
    });

    test('names the browsers of the ranges with engine_of and those they name', () {
      final Model model = parseModel(modelOf());
      expect(engineIds(model), isNot(contains('firefox')));
    });

    test('a browser the data lacks is refused', () {
      expect(() => engineReleases(compatData(), <String>['brave']),
          throwsFormatException);
    });

    test('finds a release by its number with a trailing .0 added or removed', () {
      final Lock lock = Lock(
        'ref',
        const <String, Map<String, String>>{},
        const <String, RangeFacts>{},
        engines: engineReleases(compatData(), <String>['edge', 'chrome']),
      );
      expect(engineReleaseAt(lock, 'edge', '105')!.engine, 'WebKit');
      expect(engineReleaseAt(lock, 'edge', '105.0')!.engine, 'WebKit');
      expect(engineReleaseAt(lock, 'chrome', '130.0')!.version, '130');
      expect(engineReleaseAt(lock, 'chrome', '130')!.version, '130');
      expect(engineReleaseAt(lock, 'chrome', '131'), isNull);
      expect(engineReleaseAt(lock, 'brave', '1'), isNull);
    });
  });

  group('the engine problems', () {
    test('the good case raises none, at the same and at a newer engine', () {
      expect(problemsOf(modelOf()), isEmpty);
      expect(problemsOf(modelOf(edge: '101')), isEmpty);
    });

    test('engine-unknown when the data has no release at the floor', () {
      final List<Problem> problems = problemsOf(modelOf(edge: '103'));
      expect(problems.map((Problem p) => p.kind), <String>['engine-unknown']);
      expect(problems.single.message,
          'ranges.e: the data has no release 103 of edge');
    });

    test('engine-unknown also speaks for the named range once', () {
      final List<Problem> problems = problemsOf(modelOf(chrome: '120'));
      expect(problems.map((Problem p) => p.kind), <String>['engine-unknown']);
      expect(problems.single.message,
          'ranges.c: the data has no release 120 of chrome');
    });

    test('engine-differs names both engines', () {
      final List<Problem> problems = problemsOf(modelOf(edge: '105'));
      expect(problems.map((Problem p) => p.kind), <String>['engine-differs']);
      expect(problems.single.message,
          "ranges.e: edge 105 is WebKit, but c's floor chrome 100 is Blink");
    });

    test('engine-below-rows when the engine version is older', () {
      final List<Problem> problems = problemsOf(modelOf(edge: '98'));
      expect(problems.map((Problem p) => p.kind), <String>['engine-below-rows']);
      expect(problems.single.message,
          "ranges.e: edge 98 is Blink 98, older than Blink 100 of c's floor, the oldest a row runs");
    });

    test('a range without a floor adds nothing', () {
      final Model model = parseModel('''
ranges:
  c: { tracks: bcd/chrome }
  e: { tracks: bcd/edge, engine_of: c }
${smallModel()}''');
      expect(checkCalls(model, lockFor(model), const <SourceFile>[]), isEmpty);
    });

    test('a model with engine_of and no engines in the lock is stale-lock', () {
      final Directory dir = folder(modelOf());
      final ProcessResult locked = lockIt(dir);
      expect(locked.exitCode, 0, reason: '${locked.stderr}');
      final File file = File('${dir.path}/tool/support.lock.json');
      final Lock lock = decodeLock(file.readAsStringSync());
      expect(lock.engines!.keys, <String>['chrome', 'edge']);
      expect(staleLockLines(run(dir, <String>['check', '--model', 'support.yaml'])),
          isEmpty);

      final Lock without = Lock(lock.flutterRef, lock.cards, lock.ranges,
          sources: lock.sources, calls: lock.calls);
      file.writeAsStringSync(encodeLock(without));
      expect(staleLockLines(run(dir, <String>['check', '--model', 'support.yaml'])),
          hasLength(1));
    });

    test('lock extraCalls --bcd for a range with engine_of', () {
      final Directory dir = folder(modelOf());
      final ProcessResult locked = lockIt(dir, bcd: false);
      expect(locked.exitCode, 2);
      expect(locked.stderr, contains('lock extraCalls --bcd: a range has engine_of'));
    });
  });

  group('the document', () {
    test('says the engine at the floor and where the rows run from', () {
      final Model model = parseModel(modelOf());
      final Lock lock = lockFor(model);
      final String doc = renderDoc(model, lock, deriveRows(model, lock).rows,
          const <WorldReport>[], const <Problem>[]);
      expect(
          doc,
          contains("| Edge | JavaScript | 100 and newer | 100 |  | the package's own calls; "
              'raised to 100: the oldest build; Blink 100 at its floor, the engine of Chrome, '
              'whose rows run from Blink 100 |'));
      expect(
          doc,
          contains("| Chrome | JavaScript | 100 and newer | 100 |  | the package's own calls; "
              'raised to 100: the oldest build |'));
    });

    test('the readme block is unchanged', () {
      final Model model = parseModel(modelOf());
      final Generated generated =
          generateBlocks(model, const <RunRow>[], lockFor(model));
      expect(generated.blocks['readme'], contains('| Edge | JavaScript | 100 and newer |'));
    });
  });
}
