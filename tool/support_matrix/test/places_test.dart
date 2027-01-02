import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/places.dart';
import 'package:support_matrix/src/row_keys.dart';
import 'package:support_matrix/src/types.dart';

/// A table of one hosted label, one host and one machine, [machine] changed.
Map<String, Object?> table([Map<String, Object?> machine = const <String, Object?>{}]) => <String, Object?>{
      'claimed_os': 'macos',
      'tools': <String>['xcode'],
      'login': <String, String>{'safari': '', 'screen': 'login'},
      'labels': <String, Object?>{
        'mac': <String, Object?>{'title': 'm', 'os': 'macos', 'version': '26', 'xcode': '26', 'cpu': 'arm64'},
        'box': <String, Object?>{'title': 'b', 'os': 'linux', 'cpu': 'x64'},
      },
      'machines': <String, Object?>{
        'vm': <String, Object?>{
          'for': <String>['mac'],
          'host': 'box',
          'keys': <String, String>{'macos-vm': 'arm64'},
          'os': 'macos',
          'version': '26.1',
          'xcode': '26.5',
          'cpu': 'arm64',
          'boot_minutes': 12,
          'login_minutes': 8,
          'slowdown': 2,
          'secret': false,
          'lacks': <String, String>{'screen': 'no screen'},
          'not_shown': 'no speed',
          ...machine,
        },
      },
    };

const Set<String> known = <String>{'macos-vm'};

List<String> problemsOf(Map<String, Object?> json) => <String>[
      for (final Problem p in checkPlaces(parsePlaces(jsonEncode(json)), known)) '${p.kind}: ${p.message}',
    ];

void main() {
  group('the data file', () {
    final Places places = readPlaces('data/places.json');

    test('holds no machine that cannot stand in', () {
      final Set<String> rowKeys = parseRowKeys(File('../row_keys.txt').readAsStringSync());
      expect(checkPlaces(places, rowKeys), isEmpty);
    });

    // The row key `screen` comes with the row actions' side of this change;
    // until it is in the file, this is skipped, and it runs by itself after.
    final Set<String> keys = parseRowKeys(File('../row_keys.txt').readAsStringSync());
    test('lacks only keys the row actions know', () {
      expect(<String>{for (final Machine m in places.machines.values) ...m.lacks.keys}.difference(keys), isEmpty);
    }, skip: keys.contains('screen') ? false : 'waits for the row key screen in tool/row_keys.txt');

    test('names one machine for each macOS label', () {
      expect(<String, String?>{
        for (final MapEntry<String, Label> e in places.labels.entries)
          if (e.value.os == 'macos') e.key: places.machineFor(e.key)?.name,
      }, <String, String?>{
        'macos-15': 'mac-15',
        'macos-26': 'mac-26',
        'xcode-27': 'mac-27',
        'macos-15-intel': 'mac-15-intel',
      });
    });
  });

  group('checkPlaces', () {
    test('passes a machine of the label\'s system', () {
      expect(problemsOf(table()), isEmpty);
    });

    test('passes a machine with no Xcode', () {
      expect(problemsOf(table(<String, Object?>{'xcode': ''})), isEmpty);
    });

    for (final (String, Object) change in <(String, Object)>[
      ('version', '27.0'),
      ('xcode', '27.0'),
      ('cpu', 'x64'),
      ('os', 'linux'),
    ]) {
      test('refuses another ${change.$1} as virtual-mac-system', () {
        expect(problemsOf(table(<String, Object?>{change.$1: change.$2})),
            <Matcher>[startsWith('virtual-mac-system: places.machines.vm.for: "mac" is macos 26 with xcode 26 on arm64')]);
      });
    }

    test('refuses a label the table lacks', () {
      expect(problemsOf(table(<String, Object?>{'for': <String>['gone']})),
          <String>['virtual-mac-system: places.machines.vm.for: "gone" is not a label of the table']);
    });

    test('refuses a host the table lacks, and a host with a machine of its own', () {
      expect(problemsOf(table(<String, Object?>{'host': 'gone'})),
          <String>['virtual-mac-host: places.machines.vm.host: "gone" is not a label of the table']);
      final Map<String, Object?> two = table();
      final Map<String, Object?> labels = two['labels']! as Map<String, Object?>;
      labels['other'] = labels['mac'];
      final Map<String, Object?> machines = two['machines']! as Map<String, Object?>;
      machines['second'] = <String, Object?>{
        ...machines['vm']! as Map<String, Object?>,
        'for': <String>['other'],
        'host': 'mac',
      };
      expect(problemsOf(two),
          <String>['virtual-mac-host: places.machines.second.host: "mac" has a machine itself, so nothing boots on it']);
    });

    test('refuses a key the row actions do not know', () {
      expect(problemsOf(table(<String, Object?>{'keys': <String, String>{'warp': '9'}})),
          <String>['virtual-mac-host: places.machines.vm.keys.warp: "warp" is not a key the row actions know']);
    });

    test('refuses a host the machine serves', () {
      expect(problemsOf(table(<String, Object?>{'host': 'mac'})), <String>[
        'virtual-mac-host: places.machines.vm.host: "mac" is a label the machine serves; a run tells the two apart by the label the plan answers'
      ]);
    });

    test('refuses two machines for a label', () {
      final Map<String, Object?> two = table();
      final Map<String, Object?> machines = two['machines']! as Map<String, Object?>;
      machines['other'] = machines['vm'];
      expect(problemsOf(two),
          <String>['virtual-mac-twice: places.machines.other.for: "mac" has the machine vm already; a label has one']);
    });
  });

  group('parsePlaces', () {
    test('takes a machine that lacks nothing', () {
      expect(parsePlaces(jsonEncode(table(<String, Object?>{'lacks': <String, String>{}}))).machines['vm']!.lacks, isEmpty);
    });

    void refused(Map<String, Object?> json, String message) {
      expect(() => parsePlaces(jsonEncode(json)),
          throwsA(isA<FormatException>().having((FormatException e) => e.message, 'message', message)));
    }

    test('names the place of a wrong shape', () {
      refused(table(<String, Object?>{'extra': 1}), 'places.machines.vm.extra: is not a known key');
      refused(table(<String, Object?>{'secret': 'no'}), 'places.machines.vm.secret: must be true or false');
      refused(table(<String, Object?>{'slowdown': 0}), 'places.machines.vm.slowdown: must be a whole number, 1 or above');
    });
  });

  test('a row needs a login by a key of any value, or by the value the file names', () {
    final Places places = parsePlaces(jsonEncode(table()));
    expect(places.needsLogin(<String, String>{'safari': 'true'}), isTrue);
    expect(places.needsLogin(<String, String>{'safari': 'false'}), isFalse);
    expect(places.needsLogin(<String, String>{'screen': 'login'}), isTrue);
    expect(places.needsLogin(<String, String>{'screen': 'device'}), isFalse);
  });

  group('a machine\'s lacks', () {
    final Machine machine = parsePlaces(jsonEncode(table())).machines['vm']!;

    test('count a key whose value is neither empty nor false', () {
      expect(machine.lackedBy(<String, String>{'screen': 'login'}), 'screen');
      expect(machine.lackedBy(<String, String>{'screen': ''}), isNull);
      expect(machine.lackedBy(<String, String>{'screen': 'false'}), isNull);
      expect(machine.lackedBy(const <String, String>{}), isNull);
    });
  });

  group('the processors and their pace', () {
    /// The real table of places, changed by [change].
    String changed(void Function(Map<String, Object?> top) change) {
      final Map<String, Object?> top =
          jsonDecode(File('data/places.json').readAsStringSync()) as Map<String, Object?>;
      change(top);
      return jsonEncode(top);
    }

    test('every place a machine or a row key names is measured, and every measured processor is counted', () {
      final Places places = readPlaces('data/places.json');
      expect(places.paceByKey, <String, String>{'x86sim': 'x86sim'});
      expect(places.machines['mac-26']!.pace, 'arm64-mac');
      expect(places.machines['mac-26']!.musts, <String, List<String>>{'has': <String>['avx2']});
      expect(places.machines['mac-15-intel']!.musts, isEmpty);
      expect(places.pace.slowFrom, 1.5);
      expect(places.pace.places.keys, <String>['arm64-mac', 'x86sim']);
      expect(places.processors.values.fold<int>(0, (int t, Processor p) => t + p.share), 99);
    });

    test('a table that says something it did not measure is refused', () {
      for (final (void Function(Map<String, Object?>), String) bad in <(void Function(Map<String, Object?>), String)>[
        ((Map<String, Object?> t) => ((t['pace']! as Map<String, Object?>)['x86sim']! as Map<String, Object?>)['EPYC 1'] =
            <String, Object?>{'parts': <String, int>{'a': 1}}, 'is not a processor'),
        ((Map<String, Object?> t) => t['pace_by_key'] = <String, String>{'x86sim': 'nowhere'}, 'is not a place of places.pace'),
        ((Map<String, Object?> t) => ((t['processors']! as Map<String, Object?>)['EPYC 7763']! as Map<String, Object?>)['share'] = 90, 'more than 100'),
        ((Map<String, Object?> t) => ((t['machines']! as Map<String, Object?>)['mac-26']! as Map<String, Object?>)['musts'] =
            <String, Object?>{'has': <String>['avx1024']}, 'of the flags and levels'),
        ((Map<String, Object?> t) => (t['pace']! as Map<String, Object?>)['slow_from'] = 1, 'a number above 1'),
      ]) {
        expect(() => parsePlaces(changed(bad.$1)),
            throwsA(isA<FormatException>().having((FormatException e) => e.message, 'message', contains(bad.$2))),
            reason: bad.$2);
      }
    });
  });
}
