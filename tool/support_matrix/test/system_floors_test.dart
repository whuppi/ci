import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/system_floors.dart';

/// The bionic map text [body] as a library's map file.
String lib(String body) => 'LIBC {\n$body\n};\n';

/// An Android.bp file with one ndk_library of [file] and [version].
String blueprint(String file, String version) =>
    'ndk_library {\n    name: "x",\n    symbol_file: "$file",\n    first_version: "$version",\n}\n';

void main() {
  group('bionicFloor', () {
    test('a symbol with no tag takes the first_version of its library', () {
      expect(
        bionicFloor('open', <String, String>{'libc': lib('    open;')},
            <String, String>{'libc': blueprint('libc.map.txt', '9')}),
        '9',
      );
    });

    test('a symbol tag wins over the block, and a block tag over first_version', () {
      const String map = 'LIBC_P { # introduced=28\n  global:\n    a; # introduced=30\n    b;\n};\n'
          'LIBC_Q {\n  global:\n    c;\n} LIBC_P;\n';
      final Map<String, String> bp = <String, String>{'libc': blueprint('libc.map.txt', '9')};
      expect(bionicFloor('a', <String, String>{'libc': map}, bp), '30');
      expect(bionicFloor('b', <String, String>{'libc': map}, bp), '28');
      expect(bionicFloor('c', <String, String>{'libc': map}, bp), '9');
    });

    test('a symbol that no library lists is null, and two libraries listing it throw', () {
      final Map<String, String> bp = <String, String>{
        'libc': blueprint('libc.map.txt', '9'),
        'libm': blueprint('libm.map.txt', '9'),
      };
      expect(bionicFloor('nope', <String, String>{'libc': lib('    open;')}, bp), isNull);
      expect(
        () => bionicFloor('open',
            <String, String>{'libc': lib('    open;'), 'libm': lib('    open;')}, bp),
        throwsA(isA<FormatException>()),
      );
    });

    test('an architecture-only introduced tag is refused, not read as a floor', () {
      const String map = 'LIBC_N { # introduced-arm64=24 introduced-x86=24\n  global:\n    a;\n};\n';
      expect(
        () => bionicFloor('a', <String, String>{'libc': map},
            <String, String>{'libc': blueprint('libc.map.txt', '9')}),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('glibcFloor', () {
    test('the later of the two architectures earliest version', () {
      expect(
        glibcFloor('open', <String, String>{
          'x86_64': 'GLIBC_2.2.5 open F\nGLIBC_2.34 open F\n',
          'aarch64': 'GLIBC_2.17 open F\n',
        }),
        '2.17',
      );
    });

    test('a symbol one architecture lacks is null', () {
      expect(
        glibcFloor('open', <String, String>{
          'x86_64': 'GLIBC_2.2.5 open F\n',
          'aarch64': 'GLIBC_2.17 close F\n',
        }),
        isNull,
      );
    });
  });

  group('withComputedFloors', () {
    test('a computed system with no folder of vendor files is refused', () {
      expect(
        () => withComputedFloors(
          <String, Map<String, String>>{'open': <String, String>{'ios': '15.0'}},
          <String>['open'],
          <String>{'android'},
          null,
        ),
        throwsA(isA<FormatException>()
            .having((FormatException e) => e.message, 'message', contains('--system'))),
      );
    });

    test('with no computed system tracked, the rows come back as they were', () {
      final Map<String, Map<String, String>> rows = <String, Map<String, String>>{
        'open': <String, String>{'ios': '15.0'},
      };
      expect(withComputedFloors(rows, <String>['open'], <String>{'ios'}, null), rows);
    });

    test('a symbol with no row is left to resolveCalls to refuse', () {
      expect(
        withComputedFloors(<String, Map<String, String>>{}, <String>['zzz'], <String>{'android'},
            Directory.systemTemp),
        isEmpty,
      );
    });
  });

  test('a typed android or linux value in a table is refused', () {
    expect(
      () => parseSymbols('s:\n  since: { android: "9" }\n  source:\n    android: { page: "p", quote: "q" }\n'),
      throwsA(isA<FormatException>()
          .having((FormatException e) => e.message, 'message', startsWith('symbols.s.since.android'))),
    );
  });
}
