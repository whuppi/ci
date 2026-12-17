import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/system_floors.dart';

const List<String> libraries = <String>['libc', 'libm', 'libdl'];

/// The symbol map text [body] of one library.
String lib(String body) => 'LIBC {\n$body\n};\n';

/// A blueprint with one ndk_library of [file] and [version].
String blueprint(String file, String version) =>
    'ndk_library {\n    name: "x",\n    symbol_file: "$file",\n    first_version: "$version",\n}\n';

const ComputedSystem androidBinding = ComputedSystem('android', 'bionic-map', 'BIONIC_REF', 'bionic', libraries);
const ComputedSystem linuxBinding = ComputedSystem('linux', 'glibc-abilist', 'GLIBC_REF', 'glibc', <String>['x86_64', 'aarch64']);

void main() {
  group('mapFloor', () {
    test('a symbol with no tag takes the first_version of its library', () {
      expect(
        mapFloor('open', <String, String>{'libc': lib('    open;')},
            <String, String>{'libc': blueprint('libc.map.txt', '9')}, libraries),
        '9',
      );
    });

    test('a symbol tag wins over the block, and a block tag over first_version', () {
      const String map = 'LIBC_P { # introduced=28\n  global:\n    a; # introduced=30\n    b;\n};\n'
          'LIBC_Q {\n  global:\n    c;\n} LIBC_P;\n';
      final Map<String, String> bp = <String, String>{'libc': blueprint('libc.map.txt', '9')};
      expect(mapFloor('a', <String, String>{'libc': map}, bp, libraries), '30');
      expect(mapFloor('b', <String, String>{'libc': map}, bp, libraries), '28');
      expect(mapFloor('c', <String, String>{'libc': map}, bp, libraries), '9');
    });

    test('a symbol no library lists is null, and two libraries listing it throw', () {
      final Map<String, String> bp = <String, String>{
        'libc': blueprint('libc.map.txt', '9'),
        'libm': blueprint('libm.map.txt', '9'),
      };
      expect(mapFloor('nope', <String, String>{'libc': lib('    open;')}, bp, libraries), isNull);
      expect(
        () => mapFloor('open',
            <String, String>{'libc': lib('    open;'), 'libm': lib('    open;')}, bp, libraries),
        throwsA(isA<FormatException>()),
      );
    });

    test('a codename in introduced= is refused, naming the symbol and the value', () {
      for (final String map in <String>[
        'LIBC {\n  global:\n    a; # introduced=S\n};\n',
        'LIBC_S { # introduced=S\n  global:\n    a;\n};\n',
      ]) {
        expect(
          () => mapFloor('a', <String, String>{'libc': map},
              <String, String>{'libc': blueprint('libc.map.txt', '9')}, libraries),
          throwsA(isA<FormatException>().having((FormatException e) => e.message, 'message',
              allOf(contains('symbols.a'), contains('introduced=S')))),
          reason: map,
        );
      }
    });

    test('an architecture-only introduced tag is refused, not read as a floor', () {
      const String map = 'LIBC_N { # introduced-arm64=24 introduced-x86=24\n  global:\n    a;\n};\n';
      expect(
        () => mapFloor('a', <String, String>{'libc': map},
            <String, String>{'libc': blueprint('libc.map.txt', '9')}, libraries),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('abilistFloor', () {
    test('the later of the two architectures earliest version', () {
      expect(
        abilistFloor('open', <String, String>{
          'x86_64': 'GLIBC_2.2.5 open F\nGLIBC_2.34 open F\n',
          'aarch64': 'GLIBC_2.17 open F\n',
        }),
        '2.17',
      );
    });

    test('a symbol one architecture lacks is null', () {
      expect(
        abilistFloor('open', <String, String>{
          'x86_64': 'GLIBC_2.2.5 open F\n',
          'aarch64': 'GLIBC_2.17 close F\n',
        }),
        isNull,
      );
    });
  });

  group('withComputedFloors', () {
    test('a tracked system with no folder of vendor files is refused, and names its pin', () {
      expect(
        () => withComputedFloors(
          <String, Map<String, String>>{'open': <String, String>{'ios': '15.0'}},
          <String>['open'],
          <String>{'android'},
          null,
          const <ComputedSystem>[androidBinding],
        ),
        throwsA(isA<FormatException>()
            .having((FormatException e) => e.message, 'message', allOf(contains('--system'), contains('BIONIC_REF')))),
      );
    });

    test('a system the model does not track is left alone', () {
      final Map<String, Map<String, String>> rows = <String, Map<String, String>>{
        'open': <String, String>{'ios': '15.0'},
      };
      expect(
        withComputedFloors(rows, <String>['open'], <String>{'ios'}, null,
            const <ComputedSystem>[androidBinding, linuxBinding]),
        rows,
      );
    });

    test('a symbol the vendor file does not list has no computed value for that system', () {
      final Directory system = Directory.systemTemp.createTempSync('system_floors_');
      addTearDown(() => system.deleteSync(recursive: true));
      Directory('${system.path}/bionic').createSync();
      for (final String name in libraries) {
        File('${system.path}/bionic/$name.map.txt')
            .writeAsStringSync(name == 'libc' ? lib('    open;') : '# none\n');
        File('${system.path}/bionic/$name.bp')
            .writeAsStringSync(blueprint('$name.map.txt', '9'));
      }
      final Map<String, Map<String, String>> out = withComputedFloors(
        <String, Map<String, String>>{
          'open': <String, String>{'ios': '15.0'},
          'CFRelease': <String, String>{'ios': '15.0'},
        },
        <String>['open', 'CFRelease'],
        <String>{'android'},
        system,
        const <ComputedSystem>[androidBinding],
      );
      expect(out['open'], <String, String>{'ios': '15.0', 'android': '9'});
      expect(out['CFRelease'], <String, String>{'ios': '15.0'});
    });

    test('a symbol with no row is left to resolveCalls to refuse', () {
      expect(
        withComputedFloors(<String, Map<String, String>>{}, <String>['zzz'], <String>{'android'},
            Directory.systemTemp, const <ComputedSystem>[androidBinding]),
        isEmpty,
      );
    });
  });

  test('the data file binds each system to a reader, a pin, a folder and its parts', () {
    final List<ComputedSystem> systems = readComputedSystems(
        File('data/computed_systems.yaml').readAsStringSync());
    expect(systems.map((ComputedSystem s) => s.id), <String>['android', 'linux']);
    expect(systems.first.reader, 'bionic-map');
    expect(systems.last.pin, 'GLIBC_REF');
  });

  test('a binding that names no reader is refused', () {
    expect(
      () => readComputedSystems('x:\n  reader: nope\n  pin: P\n  folder: f\n  parts: [a]\n'),
      throwsA(isA<FormatException>()
          .having((FormatException e) => e.message, 'message', contains('computed_systems.x.reader'))),
    );
  });

  test('a typed value for a computed system is refused', () {
    expect(
      () => parseSymbols(
          's:\n  since: { android: "9" }\n  source:\n    android: { page: "p", quote: "q" }\n',
          computed: <String>{'android'}),
      throwsA(isA<FormatException>()
          .having((FormatException e) => e.message, 'message', startsWith('symbols.s.since.android'))),
    );
  });
}
