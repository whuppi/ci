import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/markdown.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// A model with a computed Chrome range that has a floor of its own, an
/// Android range, two seams, one name and the exception text [exceptions].
Model callModel({
  String chrome = '{ tracks: bcd/chrome, floor: "80", why: "the oldest build we run" }',
  String exceptions = '',
}) =>
    parseModel('''
ranges:
  chrome: $chrome
  android: { stated: "24 to 37", arch: x, source: s, tracks: native/android }
seams:
  web: [lib/web]
  native: [lib/os]
names:
  navigator: Navigator
$exceptions
${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}''');

Lock lockOf(Model model, List<LockCall> calls) =>
    Lock('ref', const <String, Map<String, String>>{},
        buildLock(model, const <String, Map<String, String>>{}, 'ref').ranges,
        calls: calls);

/// The compat data with the statements [support] of the browser `chrome`
/// at `api.X`.
Map<String, Object?> data(Object? support) => <String, Object?>{
      '__meta': <String, Object?>{'version': '1.2.3'},
      'api': <String, Object?>{
        'X': <String, Object?>{
          '__compat': <String, Object?>{
            'support': <String, Object?>{'chrome': support},
          },
          'm': <String, Object?>{
            '__compat': <String, Object?>{
              'support': <String, Object?>{
                'chrome': <String, Object?>{'version_added': '5'},
              },
            },
          },
          'X': <String, Object?>{
            '__compat': <String, Object?>{
              'support': <String, Object?>{
                'chrome': <String, Object?>{'version_added': '6'},
              },
            },
          },
          'm_static': <String, Object?>{
            '__compat': <String, Object?>{
              'support': <String, Object?>{
                'chrome': <String, Object?>{'version_added': '7'},
              },
            },
          },
          'y_event': <String, Object?>{
            '__compat': <String, Object?>{
              'support': <String, Object?>{
                'chrome': <String, Object?>{'version_added': '8'},
              },
            },
          },
          'set': <String, Object?>{
            '__compat': <String, Object?>{
              'support': <String, Object?>{
                'chrome': <String, Object?>{'version_added': '9'},
              },
            },
          },
          'm2': <String, Object?>{
            '__compat': <String, Object?>{
              'support': <String, Object?>{
                'chrome': <String, Object?>{'version_added': '10'},
              },
            },
            'options_p_parameter': <String, Object?>{
              '__compat': <String, Object?>{
                'support': <String, Object?>{
                  'chrome': <String, Object?>{'version_added': '11'},
                },
              },
            },
          },
        },
        'Navigator': <String, Object?>{
          '__compat': <String, Object?>{
            'support': <String, Object?>{
              'chrome': <String, Object?>{'version_added': '1'},
            },
          },
        },
      },
    };

const Map<String, Map<String, String>> symbols = <String, Map<String, String>>{
  'fsync': <String, String>{'android': '1', 'ios': '2.0'},
  'other': <String, String>{'ios': '3.0'},
};

Resolved resolve(List<String> lines, {Object? bcd, String exceptions = ''}) =>
    resolveCalls(lines, callModel(exceptions: exceptions), bcd ?? data(<String, Object?>{'version_added': '3'}), symbols);

String? chromeSince(Object? support) {
  final Resolved r = resolve(<String>['web type X'], bcd: data(support));
  return r.calls.single.since!['chrome'];
}

LockCall webCall(String call, String key, Map<String, String> since) =>
    LockCall(call, key: key, since: since);

void main() {
  group('since of one data key', () {
    test('a plain version', () {
      expect(chromeSince(<String, Object?>{'version_added': '3'}), '3');
    });

    test('a leading ≤ is removed, true is ? and false or null is never', () {
      expect(chromeSince(<String, Object?>{'version_added': '≤37'}), '37');
      expect(chromeSince(<String, Object?>{'version_added': true}), '?');
      expect(chromeSince(<String, Object?>{'version_added': false}), 'never');
      expect(chromeSince(<String, Object?>{'version_added': null}), 'never');
    });

    test('a first statement behind flags is skipped for the second', () {
      expect(
        chromeSince(<Object?>[
          <String, Object?>{'version_added': '10', 'flags': <Object?>[]},
          <String, Object?>{'version_added': '20'},
        ]),
        '20',
      );
    });

    test('a first statement with a prefix is skipped for the second', () {
      expect(
        chromeSince(<Object?>[
          <String, Object?>{'version_added': '10', 'prefix': 'webkit'},
          <String, Object?>{'version_added': '20'},
        ]),
        '20',
      );
    });

    test('a statement with an alternative name is skipped too', () {
      expect(
        chromeSince(<Object?>[
          <String, Object?>{'version_added': '10', 'alternative_name': 'old'},
          <String, Object?>{'version_added': '20'},
        ]),
        '20',
      );
    });

    test('when every statement is skipped the version is never', () {
      expect(
        chromeSince(<Object?>[
          <String, Object?>{'version_added': '10', 'flags': <Object?>[]},
          <String, Object?>{'version_added': '12', 'prefix': 'webkit'},
        ]),
        'never',
      );
    });

    test('a browser the data lacks is never', () {
      final Resolved r = resolveCalls(
        <String>['web type X'],
        callModel(),
        <String, Object?>{
          'api': <String, Object?>{
            'X': <String, Object?>{
              '__compat': <String, Object?>{'support': <String, Object?>{}},
            },
          },
        },
        symbols,
      );
      expect(r.calls.single.since, <String, String>{'chrome': 'never'});
    });
  });

  group('a partial implementation', () {
    LockCall partialCall() => resolve(<String>['web type X'],
        bcd: data(<String, Object?>{'version_added': '3', 'partial_implementation': true})).calls.single;

    test('lock keeps the version and writes partial for the statement that is partial', () {
      final LockCall call = partialCall();
      expect(call.since, <String, String>{'chrome': '3'});
      expect(call.partial, <String>['chrome']);
      final Model model = callModel();
      final String text = encodeLock(lockOf(model, <LockCall>[call]));
      expect(text, contains('"since": {\n        "chrome": "3"\n      },\n      "partial": [\n        "chrome"\n      ]'));
      expect(decodeLock(text).calls!.single.partial, <String>['chrome']);
    });

    test('a full statement leaves partial out', () {
      final LockCall call = resolve(<String>['web type X'],
          bcd: data(<String, Object?>{'version_added': '3', 'partial_implementation': false})).calls.single;
      expect(call.partial, isNull);
      expect(encodeLock(lockOf(callModel(), <LockCall>[call])), isNot(contains('partial')));
    });

    test('only the statement that counts is looked at', () {
      final LockCall call = resolve(<String>['web type X'],
          bcd: data(<Object?>[
            <String, Object?>{'version_added': '2', 'flags': <Object?>[], 'partial_implementation': true},
            <String, Object?>{'version_added': '4'},
          ])).calls.single;
      expect(call.since, <String, String>{'chrome': '4'});
      expect(call.partial, isNull);
    });

    test('check raises partial-support for the call and the id', () {
      final Model model = callModel();
      final List<Problem> problems =
          checkCalls(model, lockOf(model, <LockCall>[partialCall()]), const <SourceFile>[]);
      expect(problems.map((Problem p) => p.kind), <String>['partial-support']);
      expect(problems.single.message, 'web type X: chrome has it only in part from 3');
    });

    test('check raises none when an exception covers the call', () {
      final Model model = callModel(exceptions: '''
exceptions:
  - { call: X.*, how: detected, variant: a1, why: fine }''');
      expect(checkCalls(model, lockOf(model, <LockCall>[partialCall()]), const <SourceFile>[]),
          isEmpty);
    });

    test('the Note cell says in part, then the exception', () {
      Model model = callModel();
      String note(Model m) {
        final String doc = renderDoc(m, lockOf(m, <LockCall>[partialCall()]),
            const <RunRow>[], const <WorldReport>[], const <Problem>[]);
        return doc.split('\n').firstWhere((String l) => l.startsWith('| `type X`'));
      }

      expect(note(model), '| `type X` | `api.X` | 3 | in part: chrome |');
      model = callModel(exceptions: '''
exceptions:
  - { call: X.*, how: detected, variant: a1, why: fine }''');
      expect(note(model), '| `type X` | `api.X` | 3 | in part: chrome; detected: fine |');
    });
  });

  group('resolving a line', () {
    test('type: api.X, and an options object when api.X is not there', () {
      expect(resolve(<String>['web type X']).calls.single.key, 'api.X');
      final LockCall none = resolve(<String>['web type Nope']).calls.single;
      expect(none.key, isNull);
      expect(none.since, isNull);
      expect(none.note, 'an options object, no data of its own');
    });

    test('construct: api.X.X, an options object when api.X is not there, no-data when only X.X is', () {
      expect(resolve(<String>['web construct X']).calls.single.key, 'api.X.X');
      expect(resolve(<String>['web construct Nope']).calls.single.note,
          'an options object, no data of its own');
      final Resolved lacking = resolve(<String>['web construct Navigator']);
      expect(lacking.problems.single.kind, 'no-data');
    });

    test('static: api.X.m_static', () {
      expect(resolve(<String>['web static X.m']).calls.single.key, 'api.X.m_static');
    });

    test('setter: an on... name is an event, another setter is its own name', () {
      expect(resolve(<String>['web setter X.ony']).calls.single.key, 'api.X.y_event');
      expect(resolve(<String>['web setter X.set']).calls.single.key, 'api.X.set');
    });

    test('member: the name as declared with one trailing underscore removed', () {
      expect(resolve(<String>['web member X.m']).calls.single.key, 'api.X.m');
      expect(resolve(<String>['web member X.m_']).calls.single.key, 'api.X.m');
    });

    test('argument: the option parameter when the data has it', () {
      final LockCall call = resolve(<String>['web argument O.p X.m2']).calls.single;
      expect(call.key, 'api.X.m2.options_p_parameter');
      expect(call.note, isNull);
      expect(call.since, <String, String>{'chrome': '11'});
    });

    test('argument: the method when it has not, with a note', () {
      final LockCall call = resolve(<String>['web argument O.q X.m2']).calls.single;
      expect(call.key, 'api.X.m2');
      expect(call.note, 'no data of its own; takes the version of X.m2');
    });

    test('argument: with - there is no key', () {
      final LockCall call = resolve(<String>['web argument O.p -']).calls.single;
      expect(call.key, isNull);
      expect(call.since, isNull);
      expect(call.note, 'an options object, no data of its own');
    });

    test('name: a mapped name, builtin and a name no one mapped', () {
      expect(resolve(<String>['web name navigator']).calls.single.key, 'api.Navigator');
      final Resolved builtin = resolveCalls(
        <String>['web name Object'],
        parseModel('''
names:
  Object: builtin
${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}'''),
        data(<String, Object?>{'version_added': '3'}),
        symbols,
      );
      expect(builtin.calls.single.key, isNull);
      expect(builtin.calls.single.note, 'a name of the language');
    });

    test('native symbol: the versions of the tracked systems the table has', () {
      expect(resolve(<String>['native symbol fsync']).calls.single.since,
          <String, String>{'android': '1'});
      expect(resolve(<String>['native symbol other']).calls.single.since, isNull);
    });

    test('a call with a key has a version for every tracked browser, in range order', () {
      final Model model = parseModel('''
ranges:
  b: { stated: "1", arch: x, source: s, tracks: bcd/firefox }
  a: { stated: "1", arch: x, source: s, tracks: bcd/chrome }
  c: { stated: "1", arch: x, source: s, tracks: bcd/firefox }
seams: { web: [w] }
${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}''');
      final Resolved r = resolveCalls(<String>['web type X'], model, data(<String, Object?>{'version_added': '3'}), symbols);
      expect(r.calls.single.since!.keys.toList(), <String>['firefox', 'chrome']);
    });
  });

  group('the problems of resolving', () {
    test('unmapped-name', () {
      expect(resolve(<String>['web name locks']).problems.single.kind, 'unmapped-name');
    });

    test('unknown-symbol', () {
      expect(resolve(<String>['native symbol zzz']).problems.single.kind, 'unknown-symbol');
    });

    test('a call counts toward a range only for the systems of its files', () {
      final Model model = fixtureModel();
      final Lock base = fixtureLock();
      Lock lockWith(Set<String>? on) => Lock(
            base.flutterRef,
            base.cards,
            base.ranges,
            calls: <LockCall>[
              LockCall('native symbol fsync',
                  since: const <String, String>{'android': '9', 'ios': '2.0'}, on: on),
            ],
          );
      expect(minimumFor(model, lockWith(null), 'android'), '9');
      expect(minimumFor(model, lockWith(const <String>{'ios'}), 'android'), isNull,
          reason: 'a call made only in an iOS file counts for no version of android');
      expect(minimumFor(model, lockWith(const <String>{'ios'}), 'ios'), '2.0');
    });

    test('stale-symbol: a row no native line uses', () {
      final List<Problem> stale = staleSymbols(<String>['native symbol fsync'], symbols);
      expect(stale.map((Problem p) => p.kind), <String>['stale-symbol']);
      expect(stale.single.message, startsWith('symbols.other:'));
      expect(staleSymbols(<String>['native symbol fsync', 'native symbol other'], symbols), isEmpty);
    });

    test('member and setter of a type the data lacks: no data of its own', () {
      for (final String line in <String>['web member Nope.name', 'web setter Nope.name']) {
        final LockCall call = resolve(<String>[line]).calls.single;
        expect(call.key, isNull);
        expect(call.since, isNull);
        expect(call.note, 'a member of an object with no data of its own');
      }
    });

    test('no-data', () {
      expect(resolve(<String>['web member X.gone']).problems.single.kind, 'no-data');
      expect(resolve(<String>['web static X.gone']).problems.single.kind, 'no-data');
    });

    test('unreadable-call, for a name and for a symbol', () {
      expect(resolve(<String>['web name ?']).problems.single.kind, 'unreadable-call');
      expect(resolve(<String>['native symbol ?']).problems.single.kind, 'unreadable-call');
    });

    test('a line with a problem has no entry', () {
      final Resolved r = resolve(<String>['web member X.gone', 'web type X']);
      expect(r.calls.map((LockCall c) => c.call), <String>['web type X']);
    });
  });

  group('checking the calls', () {
    LockCall chrome(String call, String key, String since) =>
        webCall(call, key, <String, String>{'chrome': since});

    test('a call above the floor of its range is a call-above-floor', () {
      final Model model = callModel(
          chrome: '{ stated: "80 and newer", arch: x, source: s, tracks: bcd/chrome }');
      final List<Problem> problems = checkCalls(
        model,
        lockOf(model, <LockCall>[
          chrome('web member X.m', 'api.X.m', '81'),
          chrome('web member X.n', 'api.X.n', '80'),
        ]),
        const <SourceFile>[],
      );
      expect(problems.map((Problem p) => p.kind), <String>['call-above-floor']);
      expect(problems.single.message,
          'web member X.m: chrome has it from 81; the floor of chrome is 80');
    });

    test('never is above every floor', () {
      final Model model = callModel();
      final List<Problem> problems = checkCalls(
        model,
        lockOf(model, <LockCall>[chrome('web member X.m', 'api.X.m', 'never')]),
        const <SourceFile>[],
      );
      expect(problems.single.kind, 'call-above-floor');
      expect(problems.single.message, contains('chrome has it in no version'));
    });

    test('a native call above the floor of its range is one too', () {
      final Model model = callModel();
      final List<Problem> problems = checkCalls(
        model,
        lockOf(model, const <LockCall>[
          LockCall('native symbol s', since: <String, String>{'android': '25'}),
        ]),
        const <SourceFile>[],
      );
      expect(problems.single.message,
          'native symbol s: android has it from 25; the floor of android is 24');
    });

    test('a ? is no number and is not judged', () {
      final Model model = callModel();
      expect(
        checkCalls(model, lockOf(model, <LockCall>[chrome('web member X.m', 'api.X.m', '?')]),
            const <SourceFile>[]),
        isEmpty,
      );
    });

    test('an exception covers a call, and its minimum leaves it out', () {
      final Model model = callModel(exceptions: '''
exceptions:
  - { call: X.m, how: detected, variant: a1, why: fine }''');
      final Lock lock = lockOf(model, <LockCall>[
        chrome('web member X.m', 'api.X.m', '99'),
        chrome('web member X.n', 'api.X.n', '40'),
      ]);
      expect(checkCalls(model, lock, const <SourceFile>[]), isEmpty);
      expect(minimumFor(model, lock, 'chrome'), '40');
    });

    test('without the exception the call is above the floor', () {
      final Model model = callModel(
          chrome: '{ stated: "80 and newer", arch: x, source: s, tracks: bcd/chrome }');
      final Lock lock = lockOf(model, <LockCall>[chrome('web member X.m', 'api.X.m', '99')]);
      expect(checkCalls(model, lock, const <SourceFile>[]).single.kind, 'call-above-floor');
    });

    test('Interface.* matches the interface and its members and nothing else', () {
      final CallException exception =
          parseModel(callModelText('X.*')).exceptions.single;
      expect(exception.covers('X'), isTrue);
      expect(exception.covers('X.m'), isTrue);
      expect(exception.covers('XY'), isFalse);
      expect(exception.covers('XY.m'), isFalse);
      expect(exception.covers('Y.X'), isFalse);
    });

    test('Interface.member matches that member only', () {
      final CallException exception =
          parseModel(callModelText('X.m')).exceptions.single;
      expect(exception.covers('X.m'), isTrue);
      expect(exception.covers('X'), isFalse);
      expect(exception.covers('X.m2'), isFalse);
    });

    test('a model floor that raises nothing is a stale-floor', () {
      final Model model = callModel();
      final Lock lock = lockOf(model, <LockCall>[chrome('web member X.m', 'api.X.m', '85')]);
      final List<Problem> problems = checkCalls(model, lock, const <SourceFile>[]);
      expect(problems.map((Problem p) => p.kind), <String>['stale-floor']);
      expect(problems.single.message,
          'ranges.chrome: the calls already need 85; the floor 80 raises nothing, delete it and its why');
    });

    test('a computed range with no versioned call and no floor is a no-floor', () {
      final Model model = callModel(chrome: '{ tracks: bcd/chrome }');
      final List<Problem> problems = checkCalls(model, lockOf(model, const <LockCall>[]), const <SourceFile>[]);
      expect(problems.map((Problem p) => p.kind), <String>['no-floor']);
      expect(problems.single.message,
          'ranges.chrome: no call of the seams has a version for chrome, so the range has no floor; state the range instead');
    });

    test('a computed range with a call in no version is a call-above-floor', () {
      final Model model = callModel(chrome: '{ tracks: bcd/chrome }');
      final Lock lock = lockOf(model, <LockCall>[chrome('web member X.m', 'api.X.m', 'never')]);
      final List<Problem> problems = checkCalls(model, lock, const <SourceFile>[]);
      expect(problems.map((Problem p) => p.kind), <String>['call-above-floor']);
      expect(problems.single.message, 'web member X.m: chrome has it in no version');
    });

    test('a computed range whose floor raises the calls has no problem', () {
      final Model model = callModel();
      final Lock lock = lockOf(model, <LockCall>[chrome('web member X.m', 'api.X.m', '72')]);
      expect(checkCalls(model, lock, const <SourceFile>[]), isEmpty);
    });

    test('a model without seams judges no floor', () {
      final Model model = parseModel('''
ranges:
  chrome: { tracks: bcd/chrome }
${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}''');
      expect(model.seams, isNull);
      expect(checkCalls(model, lockOf(model, const <LockCall>[]), const <SourceFile>[]), isEmpty);
    });

    test('the lock\'s floor counts when the model gives none', () {
      final Model model = callModel(
          chrome: '{ stated: "80 and newer", arch: x, source: s, tracks: bcd/chrome }');
      final Lock lock = lockOf(model, <LockCall>[chrome('web member X.m', 'api.X.m', '85')]);
      expect(checkCalls(model, lock, const <SourceFile>[]).single.message, contains('floor of chrome is 80'));
    });

    test('an exception that no scanned call matches is a stale-exception', () {
      final Model model = callModel(exceptions: '''
exceptions:
  - { call: Gone.*, how: ignored, why: fine }''');
      final List<Problem> problems = checkCalls(model, lockOf(model, const <LockCall>[]), const <SourceFile>[]);
      expect(problems.map((Problem p) => p.kind), <String>['stale-exception']);
    });

    test('an import of the outside world outside every seam is a call-outside-seam', () {
      final Model model = callModel();
      final List<Problem> problems = checkCalls(model, lockOf(model, const <LockCall>[]), const <SourceFile>[
        (path: 'lib/web/a.dart', text: "import 'dart:js_interop';\n"),
        (path: './lib/plain.dart', text: "import 'dart:ffi';\nimport 'package:web/web.dart';\nimport 'dart:async';\n"),
      ]);
      expect(problems.map((Problem p) => p.kind), <String>['call-outside-seam', 'call-outside-seam']);
      expect(problems.first.message, contains('lib/plain.dart'));
      expect(problems.first.message, contains('dart:ffi'));
    });

    test('a model without seams is not judged', () {
      final Model model = parseModel(smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')]));
      expect(
        checkCalls(model, null, const <SourceFile>[(path: 'lib/a.dart', text: "import 'dart:ffi';")]),
        isEmpty,
      );
    });
  });

  group('the minimum', () {
    test('is the greatest first version of the calls that are not excepted', () {
      final Model model = callModel();
      final Lock lock = lockOf(model, <LockCall>[
        webCall('web type X', 'api.X', <String, String>{'chrome': '24'}),
        webCall('web member X.m', 'api.X.m', <String, String>{'chrome': '72'}),
        const LockCall('web construct O', note: 'none'),
      ]);
      expect(minimumFor(model, lock, 'chrome'), '72');
    });

    test('is the floor of a computed range when its calls alone decide it', () {
      final Model model = callModel(chrome: '{ tracks: bcd/chrome }');
      final Lock lock = lockOf(model, <LockCall>[
        webCall('web member X.m', 'api.X.m', <String, String>{'chrome': '72'}),
      ]);
      expect(effectiveFloor(model, lock, 'chrome'), '72');
      expect(supportedPhrase(model, lock, 'chrome', lock.ranges['chrome']!), '72 and newer');
    });

    test('is raised by the model floor of a computed range', () {
      final Model model = callModel();
      final Lock lock = lockOf(model, <LockCall>[
        webCall('web member X.m', 'api.X.m', <String, String>{'chrome': '72'}),
      ]);
      expect(effectiveFloor(model, lock, 'chrome'), '80');
      expect(supportedPhrase(model, lock, 'chrome', lock.ranges['chrome']!), '80 and newer');
    });

    test('is the model floor of a computed range when no call has a version', () {
      final Model model = callModel();
      final Lock lock = lockOf(model, const <LockCall>[]);
      expect(effectiveFloor(model, lock, 'chrome'), '80');
    });

    test('is no floor of a computed range with no version and no model floor', () {
      final Model model = callModel(chrome: '{ tracks: bcd/chrome }');
      final Lock lock = lockOf(model, const <LockCall>[]);
      expect(effectiveFloor(model, lock, 'chrome'), isNull);
      expect(supportedPhrase(model, lock, 'chrome', lock.ranges['chrome']!), '');
      expect(effectiveFloor(model, null, 'chrome'), isNull);
    });

    test('is the lock floor of a stated range, whatever its calls need', () {
      final Model model = callModel();
      final Lock lock = lockOf(model, <LockCall>[
        webCall('web member X.m', 'api.X.m', <String, String>{'android': '30'}),
      ]);
      expect(effectiveFloor(model, lock, 'android'), '24');
    });

    test('is never when a call is in no version', () {
      final Model model = callModel();
      final Lock lock = lockOf(model, <LockCall>[
        webCall('web member X.m', 'api.X.m', <String, String>{'chrome': 'never'}),
      ]);
      expect(minimumFor(model, lock, 'chrome'), 'never');
    });
  });
}

/// The text of [callModel] with an exception that has the pattern [call].
String callModelText(String call) => '''
ranges:
  chrome: { tracks: bcd/chrome }
exceptions:
  - { call: "$call", how: detected, variant: a1, why: fine }
${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}''';
