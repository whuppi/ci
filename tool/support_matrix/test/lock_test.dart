import 'package:test/test.dart';

import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// The facts `parsePhrase` must give: the phrase, floor, newest and latest.
void expectFacts(
  String text,
  String phrase,
  String? floor,
  String? newest,
  int? latest,
) {
  final RangeFacts facts = parsePhrase(text);
  expect(facts.phrase, phrase);
  expect(facts.floor, floor);
  expect(facts.newest, newest);
  expect(facts.latest, latest);
}

void main() {
  final Map<String, Map<String, String>> cards =
      parseCards(fixture('supported-platforms.md'));

  group('parseCards', () {
    test('reads the ten cards in order and keeps the two attributes read', () {
      expect(cards.keys, <String>[
        'Android',
        'iOS',
        'Windows',
        'macOS',
        'Debian (Linux)',
        'Ubuntu (Linux)',
        'Chrome',
        'Firefox',
        'Safari',
        'Edge',
      ]);
      expect(cards['Android']!.keys, <String>['arch', 'supported']);
      expect(cards['Android']!['supported'], '24 to 37');
      expect(cards['Safari']!['arch'],
          'JavaScript, WebAssembly (26.2+ with opt-in)');
    });

    test('a card without a name is skipped', () {
      expect(parseCards('<PlatformCard arch="x" supported="1 to 2" />'), isEmpty);
    });
  });

  group('parsePhrase on the fixture cards', () {
    test('Android', () => expectFacts(cards['Android']!['supported']!, '24 to 37', '24', '37', null));
    test('iOS', () => expectFacts(cards['iOS']!['supported']!, '15 to 27', '15', '27', null));
    test('Windows', () => expectFacts(cards['Windows']!['supported']!, '10, 11', '10', '11', null));
    test('macOS', () {
      expectFacts(cards['macOS']!['supported']!, 'Monterey (12) to Golden Gate (27)',
          '12', '27', null);
    });
    test('Debian', () => expectFacts(cards['Debian (Linux)']!['supported']!, '10 to 13', '10', '13', null));
    test('Ubuntu', () {
      expectFacts(cards['Ubuntu (Linux)']!['supported']!, '20.04 LTS to 24.04 LTS',
          '20.04', '24.04', null);
    });
    for (final String name in <String>['Chrome', 'Firefox', 'Edge']) {
      test('$name: a linked Latest 2', () {
        expectFacts(cards[name]!['supported']!, 'Latest 2', null, null, 2);
      });
    }
    test('Safari', () => expectFacts(cards['Safari']!['supported']!, '15.6 and newer', '15.6', null, null));
    test('a list of three', () => expectFacts('15, 26, 27', '15, 26, 27', '15', '27', null));

    test('a phrase with no number throws', () {
      expect(() => parsePhrase('current and previous'), throwsFormatException);
      expect(() => parsePhrase('Latest'), throwsFormatException);
    });
  });

  group('compareVersions', () {
    test('compares part by part', () {
      expect(compareVersions('26.04', '24.04'), 1);
      expect(compareVersions('9', '10'), -1);
      expect(compareVersions('15.6', '15.6.0'), 0);
      expect(compareVersions('15.10', '15.9'), 1);
    });
  });

  group('the lock', () {
    final Model model = fixtureModel();
    const String ref = '080d98a0314d1ea7de80d9d9f577a4b6feb08f2e';

    test('built from the fixture cards, with the golden calls, it is the golden lock', () {
      final Lock golden = decodeLock(fixture('golden/support.lock.json'));
      final Lock built = buildLock(model, cards, ref);
      expect(
        encodeLock(Lock(built.flutterRef, built.cards, built.ranges,
            sources: golden.sources, calls: golden.calls)),
        fixture('golden/support.lock.json'),
      );
    });

    test('a lock without calls writes neither sources nor calls', () {
      expect(encodeLock(buildLock(model, cards, ref)),
          isNot(contains('"calls"')));
      expect(encodeLock(buildLock(model, cards, ref)),
          isNot(contains('"sources"')));
    });

    test('decoding the golden lock and encoding it again changes nothing', () {
      final String text = fixture('golden/support.lock.json');
      expect(encodeLock(decodeLock(text)), text);
    });

    test('a range of a card the file lacks is an unknown-card', () {
      final Map<String, Map<String, String>> fewer =
          Map<String, Map<String, String>>.of(cards)..remove('Safari');
      expect(
        () => buildLock(model, fewer, ref),
        throwsA(isA<LockProblem>()
            .having((LockProblem e) => e.problem.kind, 'kind', 'unknown-card')),
      );
    });

    test('a card whose phrase has no number is a bad-phrase', () {
      final Map<String, Map<String, String>> odd =
          Map<String, Map<String, String>>.of(cards)
            ..['Safari'] = <String, String>{'arch': 'x', 'supported': 'recent ones'};
      expect(
        () => buildLock(model, odd, ref),
        throwsA(isA<LockProblem>()
            .having((LockProblem e) => e.problem.kind, 'kind', 'bad-phrase')),
      );
    });

    test('a lock that is not JSON of the right shape throws a FormatException', () {
      expect(() => decodeLock('[]'), throwsFormatException);
      expect(() => decodeLock('{"flutter": {"ref": 1}}'), throwsFormatException);
    });
  });

  group('templates', () {
    const RangeFacts facts = RangeFacts(phrase: 'p', arch: 'a', floor: '24', newest: '37');
    const RangeFacts floorOnly = RangeFacts(phrase: 'p', arch: 'a', floor: '15.6');

    test('fillTemplates replaces both numbers', () {
      expect(fillTemplates('API {floor} to {newest}', facts, '24'), 'API 24 to 37');
      expect(fillTemplates('plain', null, null), 'plain');
    });

    test('a missing number gives null', () {
      expect(fillTemplates('v{newest}', floorOnly, '15.6'), isNull);
      expect(fillTemplates('v{floor}', null, null), isNull);
      expect(fillTemplates('v{floor}', floorOnly, null), isNull);
    });

    test('rangeNameFor follows the factor\'s range', () {
      const Factor named =
          Factor('f', <FactorValue>[], FactorSource.free, null, range: FactorRange.named('r'));
      const Factor chosen = Factor('f', <FactorValue>[], FactorSource.free, null,
          range: FactorRange.chosen('b', <String, String>{'x': 'rx', 'y': 'ry'}));
      const Factor none = Factor('f', <FactorValue>[], FactorSource.free, null);
      expect(rangeNameFor(named, (String _) => 'x'), 'r');
      expect(rangeNameFor(chosen, (String _) => 'y'), 'ry');
      expect(rangeNameFor(none, (String _) => 'x'), isNull);
    });
  });
}
