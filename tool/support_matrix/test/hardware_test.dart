import 'package:test/test.dart';

import 'package:support_matrix/src/hardware.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/places.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';

final Places places = readPlaces('data/places.json');

Hardware ask(Map<String, Object?> node, {bool claim = false}) =>
    parseHardware(node, 'at', places, claim: claim);

void refused(Object? node, String message, {bool claim = false}) {
  expect(
      () => parseHardware(node, 'at', places, claim: claim),
      throwsA(isA<FormatException>()
          .having((FormatException e) => e.message, 'message', contains(message))),
      reason: message);
}

/// A model of one Linux check with a factor from the runner that the draw finds,
/// and one Mac check in a virtual Mac.
Derived derived({String check = '', String value = 'slow: { title: slow processor, hardware: { speed: slow } }', String row = '', String runner = 'ubuntu-24.04', String extra = ''}) {
  final Model model = parseModel('''
virtual_macs: true
generated: []
runners:
  ubuntu-24.04: { title: ubuntu-x64,  at: { system: linux } }
  macos-26:     { title: macos-arm64, at: { system: macos } }
checks:
  test: { group: pkg, title: Unit, world: native, kind: test, subject: product, timeout_minutes: 40$check }
worlds:
  native:
    view: [system]
    factors:
      check:  { from: check }
      system: { from: runner, values: [linux, macos] }
      speed:
        from: runner
        values:
          any: {}
          $value
rows:
  - { cell: native/test/linux/any, runner: ubuntu-24.04 }
  - { cell: native/test/linux/slow, runner: $runner$row }
$extra''', places: places);
  return deriveRows(model);
}

void main() {
  test('the traits are read, one or a list, and a wish beside them', () {
    final Hardware a = ask(<String, Object?>{'maker': 'intel', 'has': <String>['avx512f'], 'prefer': <String, Object?>{'speed': 'fast'}});
    expect(a.words(), 'maker=intel has=avx512f');
    expect(a.prefer!.words(), 'speed=fast');
    expect(ask(<String, Object?>{'maker': <String>['intel', 'amd'], 'model': 'EPYC 7763'}).words(), 'maker=intel,amd model=EPYC_7763');
    expect(ask(<String, Object?>{'prefer': <String, Object?>{'speed': 'fast'}}).noMust, isTrue);
  });

  test('every mistake an author can make is refused in its own words', () {
    refused('fast', 'must be a map; write hardware: { speed: fast }');
    refused(<String, Object?>{}, 'at: is empty');
    refused(<String, Object?>{'vendor': 'intel'}, 'at.vendor: is not a known key; hardware is asked for by maker, speed, has, lacks and model');
    refused(<String, Object?>{'maker': 'Intel'}, '"Intel" is not a maker (amd, intel)');
    refused(<String, Object?>{'speed': 'faster'}, '"faster" is not a speed (fast, slow)');
    refused(<String, Object?>{'speed': <String>['fast', 'slow']}, 'takes one word; every processor ci measured is fast or slow');
    refused(<String, Object?>{'has': <String>['avx512']}, '"avx512" is no flag of a processor ci has seen');
    refused(<String, Object?>{'has': <String>['avx2'], 'lacks': <String>['avx2']}, '"avx2" is in has too');
    refused(<String, Object?>{'speed': 'fast', 'prefer': <String, Object?>{'speed': 'fast'}}, 'a trait is a must or a wish, never both');
    refused(<String, Object?>{'prefer': <String, Object?>{'speed': 'slow'}}, 'slow is asked for to prove something, so it is a must');
    refused(<String, Object?>{'prefer': <String, Object?>{'prefer': <String, Object?>{}}}, 'at.prefer.prefer: is not a known key');
    refused(<String, Object?>{'prefer': <String, Object?>{}}, 'at.prefer: is empty');
    refused(<String, Object?>{'speed': 'slow', 'prefer': <String, Object?>{'maker': 'intel'}}, 'a value that comes from the runner is a claim', claim: true);
  });

  test('musts join, a wish gives way to a must, and two values of one trait clash', () {
    final (Hardware joined, String? clash) = joinHardware(<(String, Hardware)>[
      ('the check', ask(<String, Object?>{'has': <String>['avx2'], 'prefer': <String, Object?>{'speed': 'fast', 'maker': 'intel'}})),
      ('the value x', ask(<String, Object?>{'has': <String>['avx512f'], 'maker': 'amd'})),
    ]);
    expect(clash, isNull);
    expect(joined.words(), 'maker=amd has=avx2,avx512f');
    expect(joined.prefer!.words(), 'speed=fast');
    final (_, String? two) = joinHardware(<(String, Hardware)>[
      ('the check', ask(<String, Object?>{'maker': 'amd'})),
      ('the value intel', ask(<String, Object?>{'maker': 'intel'})),
    ]);
    expect(two, 'the check asks maker amd and the value intel asks maker intel');
  });

  test('the shares are of the counted draws, and speed is by the place measured', () {
    expect(shareOf(ask(<String, Object?>{'maker': 'amd'}), null, places).round(), 64);
    expect(shareOf(ask(<String, Object?>{'speed': 'slow'}), 'arm64-mac', places).round(), 38);
    expect(shareOf(ask(<String, Object?>{'speed': 'fast'}), 'arm64-mac', places).round(), 58);
    expect(shareOf(ask(<String, Object?>{'speed': 'fast'}), 'x86sim', places).round(), 29);
    expect(shareOf(ask(<String, Object?>{'maker': 'intel', 'speed': 'slow'}), 'arm64-mac', places).round(), 14);
  });

  test('a found value is taken by no label and judged on its row', () {
    final Derived d = derived(value: 'slow: { title: slow processor, hardware: { maker: intel } }');
    expect(d.problems, isEmpty, reason: '${d.problems.map((Problem p) => p.message).toList()}');
    final RunRow row = d.rows.singleWhere((RunRow r) => r.name.contains('slow processor'));
    expect(row.hardware.words(), 'maker=intel');
    expect(row.name, 'pkg: Unit slow processor (ubuntu-x64) [portability]');
    expect(d.notes, contains(contains('maker intel is 36 % of draws')));
  });

  test('a label may not promise a found value', () {
    expect(
        () => parseModel('''
runners:
  ubuntu-24.04: { title: ubuntu-x64, at: { system: linux, speed: slow } }
checks:
  test: { group: pkg, title: Unit, world: native, kind: test, subject: product, timeout_minutes: 40 }
worlds:
  native:
    view: [system]
    factors:
      check:  { from: check }
      system: { from: runner, values: [linux] }
      speed: { from: runner, values: { any: {}, slow: { hardware: { speed: slow } } } }
rows: [ { cell: native/test/linux/any, runner: ubuntu-24.04 } ]
''', places: places),
        throwsA(isA<FormatException>().having((FormatException e) => e.message, 'message',
            contains('runners.ubuntu-24.04.at.speed: "slow" is found by the draw'))));
  });

  test('the problems of a row', () {
    List<String> names(Derived d) => <String>[for (final Problem p in d.problems) p.kind];
    // a speed nobody measured on plain Linux
    expect(names(derived()), contains('hardware-unmeasured'));
    // a must that few draws meet
    expect(names(derived(value: 'slow: { hardware: { maker: intel, model: "8370C" } }')), contains('hardware-rare'));
    // two values of one trait
    expect(names(derived(check: ', hardware: { maker: amd }', value: 'slow: { hardware: { maker: intel } }')), contains('hardware-conflict'));
    // a wish on a row with a short limit
    expect(names(derived(check: ', hardware: { prefer: { maker: intel } }, virtual_mac_minutes: 20', value: 'slow: { hardware: { maker: amd } }')), isNot(contains('hardware-short')));
    expect(names(derived(value: 'slow: { hardware: { maker: amd } }', row: ', timeout_minutes: 20, hardware: { prefer: { model: "7763" } }')), contains('hardware-short'));
  });
}
