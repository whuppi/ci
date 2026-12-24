@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/probe.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

final String script = File('bin/support_matrix.dart').absolute.path;

const String arrayAt = 'javascript.builtins.Array.at';

String needsModel({
  String extraCalls = '''
extra_calls:
  - { key: javascript.builtins.Array.at, why: "dart2js calls it where an async function rethrows" }
  - { key: javascript.builtins.Promise, why: "an async function is a promise" }''',
  String ranges = '''
ranges:
  c: { tracks: bcd/chrome }''',
  String top = '',
}) =>
    'lock: tool/support.lock.json\n$ranges\n$extraCalls\n$top\n${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}';

void expectMessage(String yaml, String message) {
  expect(
    () => parseModel(yaml),
    throwsA(isA<FormatException>()
        .having((FormatException e) => e.message, 'message', message)),
  );
}

Map<String, Object?> support(String chrome, String firefox, String safari) =>
    <String, Object?>{
      '__compat': <String, Object?>{
        'support': <String, Object?>{
          'chrome': <String, Object?>{'version_added': chrome},
          'firefox': <String, Object?>{'version_added': firefox},
          'safari': <String, Object?>{'version_added': safari},
        },
      },
    };

String bcdText() => jsonEncode(<String, Object?>{
      '__meta': <String, Object?>{'version': '1.2.3'},
      'javascript': <String, Object?>{
        'builtins': <String, Object?>{
          'Array': <String, Object?>{'at': support('92', '90', '15.4')},
          'Promise': support('32', '29', '8'),
        },
      },
    });

/// A temporary folder with the model [text], its compat data and an empty
/// card file.
Directory needsFolder(String text) {
  final Directory dir = Directory.systemTemp.createTempSync('support_needs_');
  addTearDown(() => dir.deleteSync(recursive: true));
  File('${dir.path}/support.yaml').writeAsStringSync(text);
  File('${dir.path}/bcd.json').writeAsStringSync(bcdText());
  File('${dir.path}/cards.md').writeAsStringSync('');
  return dir;
}

ProcessResult run(Directory dir, List<String> args) => Process.runSync(
      Platform.resolvedExecutable,
      <String>[script, ...args],
      workingDirectory: dir.path,
    );

ProcessResult lockIt(Directory dir) => run(dir, <String>[
      'lock',
      '--model',
      'support.yaml',
      '--flutter',
      'cards.md',
      '--flutter-ref',
      'abc',
      '--bcd',
      'bcd.json',
    ]);

List<String> staleLockLines(ProcessResult result) => <String>[
      for (final String l in '${result.stderr}'.split('\n'))
        if (l.startsWith('ERROR stale-lock: ')) l,
    ];

void main() {
  group('the extraCalls key', () {
    test('reads key and why in order', () {
      final Model model = parseModel(needsModel());
      expect(model.extraCalls.map((ExtraCall n) => n.key),
          <String>[arrayAt, 'javascript.builtins.Promise']);
      expect(model.extraCalls.first.why, 'dart2js calls it where an async function rethrows');
      expect(model.extraCalls.first.line, 'web need $arrayAt');
      expect(model.seams, isNull);
    });

    test('is optional and defaults to none', () {
      expect(parseModel(smallModel()).extraCalls, isEmpty);
    });

    test('refuses an empty key, an empty part and an api. path', () {
      expectMessage(needsModel(extraCalls: 'extra_calls:\n  - { key: "", why: w }'),
          'extraCalls[0].key: is empty');
      expectMessage(needsModel(extraCalls: 'extra_calls:\n  - { key: "javascript..at", why: w }'),
          'extraCalls[0].key: "javascript..at" has an empty part');
      expectMessage(needsModel(extraCalls: 'extra_calls:\n  - { key: "javascript.", why: w }'),
          'extraCalls[0].key: "javascript." has an empty part');
      expectMessage(needsModel(extraCalls: 'extra_calls:\n  - { key: api.IDBFactory.open, why: w }'),
          "extraCalls[0].key: a browser API of the package's own code belongs in a seam folder, where the scan finds it");
    });

    test('needs a key and a why, and takes no other key', () {
      expectMessage(needsModel(extraCalls: 'extra_calls:\n  - { why: w }'), 'extraCalls[0].key: is missing');
      expectMessage(needsModel(extraCalls: 'extra_calls:\n  - { key: a.b }'), 'extraCalls[0].why: is missing');
      expectMessage(needsModel(extraCalls: 'extra_calls:\n  - { key: a.b, why: "" }'),
          'extraCalls[0].why: is empty');
      expectMessage(needsModel(extraCalls: 'extra_calls:\n  - { key: a.b, why: w, more: 1 }'),
          'extraCalls[0].more: is not a known key');
    });

    test('refuses a key listed twice', () {
      expectMessage(
          needsModel(extraCalls: 'extra_calls:\n  - { key: a.b, why: w }\n  - { key: a.b, why: v }'),
          'extraCalls[1].key: "a.b" is listed twice');
    });

    test('an exception may name the full key of a need', () {
      final Model model = parseModel(needsModel(top: '''
exceptions:
  - { call: $arrayAt, how: ignored, why: fine }
  - { call: "javascript.builtins.Promise.*", how: ignored, why: fine }'''));
      expect(model.exceptions, hasLength(2));
    });
  });

  group('lock and check with extraCalls', () {
    test('lock writes one call per need, and the floor of Chrome is 92', () {
      final Directory dir = needsFolder(needsModel());
      final ProcessResult locked = lockIt(dir);
      expect(locked.exitCode, 0, reason: '${locked.stderr}');
      final Lock lock =
          decodeLock(File('${dir.path}/tool/support.lock.json').readAsStringSync());
      expect(lock.calls!.map((LockCall c) => c.call), <String>[
        'web need $arrayAt',
        'web need javascript.builtins.Promise',
      ]);
      final LockCall at = lock.calls!.first;
      expect(at.key, arrayAt);
      expect(at.note, 'dart2js calls it where an async function rethrows');
      expect(at.since, <String, String>{'chrome': '92'});
      final Model model = parseModel(File('${dir.path}/support.yaml').readAsStringSync());
      expect(effectiveFloor(model, lock, 'c'), '92');
      expect(supportedPhrase(model, lock, 'c', lock.ranges['c']!), '92 and newer');
    });

    test('check finds the lock current, then stale when an entry is removed or its why changes', () {
      final Directory dir = needsFolder(needsModel());
      expect(lockIt(dir).exitCode, 0);
      expect(staleLockLines(run(dir, <String>['check', '--model', 'support.yaml'])), isEmpty);

      final File model = File('${dir.path}/support.yaml');
      final String text = model.readAsStringSync();

      model.writeAsStringSync(text.replaceFirst(
          '\n  - { key: javascript.builtins.Promise, why: "an async function is a promise" }', ''));
      expect(
          staleLockLines(run(dir, <String>['check', '--model', 'support.yaml'])), hasLength(1));

      model.writeAsStringSync(
          text.replaceFirst('an async function is a promise', 'another reason'));
      expect(
          staleLockLines(run(dir, <String>['check', '--model', 'support.yaml'])), hasLength(1));

      model.writeAsStringSync(text.replaceFirst('javascript.builtins.Promise', 'javascript.builtins.Map'));
      expect(
          staleLockLines(run(dir, <String>['check', '--model', 'support.yaml'])), hasLength(1));
    });

    test('check finds the lock of a range with needs_features current, stale when a feature changes', () {
      final Directory dir = needsFolder(needsModel(
          ranges: 'ranges:\n  c: { tracks: bcd/chrome, needs_features: [javascript.builtins.Promise] }'));
      expect(lockIt(dir).exitCode, 0);
      expect(staleLockLines(run(dir, <String>['check', '--model', 'support.yaml'])), isEmpty);

      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(model.readAsStringSync().replaceFirst(
          'needs_features: [javascript.builtins.Promise]', 'needs_features: [$arrayAt]'));
      expect(
          staleLockLines(run(dir, <String>['check', '--model', 'support.yaml'])), hasLength(1));
    });

    test('a path the data lacks is a no-data naming the key, and nothing is written', () {
      final Directory dir = needsFolder(needsModel(
          extraCalls: 'extra_calls:\n  - { key: javascript.builtins.Array.nope, why: w }'));
      final ProcessResult locked = lockIt(dir);
      expect(locked.exitCode, 1);
      expect(locked.stderr,
          contains('ERROR no-data: web need javascript.builtins.Array.nope: the data has no javascript.builtins.Array.nope'));
      expect(File('${dir.path}/tool/support.lock.json').existsSync(), isFalse);
    });

    test('the document lists the need with its why', () {
      final Directory dir = needsFolder(needsModel());
      expect(lockIt(dir).exitCode, 0);
      final ProcessResult doc = run(dir, <String>['doc', '--model', 'support.yaml']);
      expect(doc.exitCode, 0, reason: '${doc.stderr}');
      expect(
          doc.stdout,
          contains('| `need $arrayAt` | `$arrayAt` | 92 | '
              'dart2js calls it where an async function rethrows |'));
    });
  });

  group('what the lock\'s need calls mean elsewhere', () {
    Model modelOf(String top, {String ranges = 'ranges:\n  c: { tracks: bcd/chrome }'}) =>
        parseModel(needsModel(top: top, ranges: ranges));

    Lock lockWith(Model model) => Lock('ref', const <String, Map<String, String>>{},
        buildLock(model, const <String, Map<String, String>>{}, 'ref').ranges,
        calls: <LockCall>[
          const LockCall('web need $arrayAt',
              key: arrayAt, note: 'why', since: <String, String>{'chrome': '92'}),
          const LockCall('web need javascript.builtins.Promise',
              key: 'javascript.builtins.Promise',
              since: <String, String>{'chrome': '32'},
              partial: <String>['chrome']),
        ]);

    test('an exception with the full key takes the call out of the minimum', () {
      final Model model = modelOf('exceptions:\n  - { call: $arrayAt, how: ignored, why: fine }');
      final Lock lock = lockWith(model);
      expect(minimumFor(model, lock, 'c'), '32');
      expect(isExcepted(model, lock.calls!.first), isTrue);
      expect(isExcepted(model, lock.calls!.last), isFalse);
    });

    test('a need is a web call for a stated range, and for partial support', () {
      final Model model = modelOf('', ranges: 'ranges:\n  c: { stated: "80 and newer", arch: x, source: s, tracks: bcd/chrome }');
      final Lock lock = lockWith(model);
      final List<String> kinds = checkCalls(model, lock, const <SourceFile>[])
          .map((Problem p) => p.kind)
          .toList();
      expect(kinds, <String>['call-above-floor', 'partial-support']);
    });

    test('an exception no call matches is stale, a need counts as a call', () {
      final Model model = modelOf(
          'exceptions:\n  - { call: javascript.builtins.Set.*, how: ignored, why: fine }');
      final List<String> kinds = checkCalls(model, lockWith(model), const <SourceFile>[])
          .map((Problem p) => p.kind)
          .toList();
      expect(kinds, contains('stale-exception'));
    });

    test('a model with needs and no seams judges the floor of a computed range', () {
      final Model model = modelOf('', ranges: 'ranges:\n  c: { tracks: bcd/chrome, floor: "90", why: w }');
      final List<String> kinds = checkCalls(model, lockWith(model), const <SourceFile>[])
          .map((Problem p) => p.kind)
          .toList();
      expect(kinds, <String>['stale-floor', 'partial-support']);
    });
  });

  group('the probe', () {
    test('has an entry for a global member and a global, and none for another path', () {
      final Model model = parseModel('probe: p.dart\n${needsModel(extraCalls: '''
extra_calls:
  - { key: javascript.builtins.Array.at, why: w }
  - { key: javascript.builtins.Promise, why: w }
  - { key: javascript.grammar.optional_chaining, why: w }
  - { key: javascript.builtins.A.b.c, why: w }
exceptions:
  - { call: javascript.builtins.Promise, how: ignored, why: fine }''')}');
      Lock lock = buildLock(model, const <String, Map<String, String>>{}, 'ref');
      lock = Lock(lock.flutterRef, lock.cards, lock.ranges, calls: <LockCall>[
        for (final ExtraCall need in model.extraCalls)
          LockCall(need.line, key: need.key, note: need.why),
      ]);
      final String text = renderProbe(model, lock);
      expect(
          text,
          contains("    call: 'web need $arrayAt',\n"
              "    owner: 'Array.prototype',\n"
              "    property: 'at',\n"
              '    excepted: false,\n'));
      expect(text, contains("call: 'web need javascript.builtins.Promise',"));
      expect(text, contains("owner: '',"));
      expect(text, contains("property: 'Promise',"));
      expect(text, contains('excepted: true,'));
      expect(text, isNot(contains('optional_chaining')));
      expect(text, isNot(contains('A.b.c')));
    });

    test('a model with needs and a probe path needs no seams', () {
      expect(() => parseModel('probe: p.dart\n${needsModel()}'), returnsNormally);
    });
  });

  group('the order of the lines', () {
    test('the need lines sort among the scanned ones', () {
      final Model model = parseModel(needsModel());
      expect(
        expectedLines(model, <String>['native symbol close', 'web type URL', 'web name locks']),
        <String>[
          'native symbol close',
          'web name locks',
          'web need $arrayAt',
          'web need javascript.builtins.Promise',
          'web type URL',
        ],
      );
    });
  });
}
