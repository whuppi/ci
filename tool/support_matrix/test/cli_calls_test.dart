@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'helpers.dart';

final String script = File('bin/support_matrix.dart').absolute.path;

ProcessResult gate(List<String> args, String cwd) => Process.runSync(
      Platform.resolvedExecutable,
      <String>[script, ...args],
      workingDirectory: cwd,
    );

List<String> lines(Object? text) =>
    '$text'.split('\n').where((String l) => l.isNotEmpty).toList();

int count(ProcessResult result, String kind) => lines(result.stderr)
    .where((String l) => l.startsWith('ERROR $kind: '))
    .length;

const List<String> checkArgs = <String>['check', '--model', 'support.yaml'];

List<String> lockArgs({bool bcd = true}) => <String>[
      'lock',
      '--model',
      'support.yaml',
      '--flutter',
      'supported-platforms.md',
      '--flutter-ref',
      '080d98a0314d1ea7de80d9d9f577a4b6feb08f2e',
      if (bcd) ...<String>['--bcd', 'bcd.json'],
      '--system',
      'system',
      '--native',
      'native_symbols.yaml',
    ];

void main() {
  test('lock: a package with no native call and no table passes in silence', () {
    final Directory dir = scanCopy();
    File('${dir.path}/native_symbols.yaml').deleteSync();
    File('${dir.path}/lib/src/os/flush.dart').writeAsStringSync('int flush(int x) => x;\n');
    final ProcessResult result = gate(<String>[
      'lock',
      '--model',
      'support.yaml',
      '--flutter',
      'supported-platforms.md',
      '--flutter-ref',
      '080d98a0314d1ea7de80d9d9f577a4b6feb08f2e',
      '--bcd',
      'bcd.json',
    ], dir.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stderr, isEmpty);
    expect(File('${dir.path}/support.lock.json').existsSync(), isTrue);
  });

  test('lock: a native call with no value for a tracked system is a problem naming both', () {
    final Directory dir = scanCopy();
    File('${dir.path}/lib/src/os/flush.dart').writeAsStringSync(
        "import 'dart:ffi';\n\n"
        "final DynamicLibrary _process = DynamicLibrary.process();\n\n"
        "/// Opens a descriptor.\n"
        "final int Function(int) openFd = _process\n"
        "    .lookupFunction<Int Function(Int), int Function(int)>('open');\n");
    File('${dir.path}/native_symbols.yaml').writeAsStringSync(
        'open:\n  since: { ios: "15.0" }\n  source:\n    ios: { page: "p", quote: "q" }\n');
    final ProcessResult result = gate(lockArgs(), dir.path);
    expect(result.exitCode, 1, reason: '${result.stderr}');
    expect(count(result, 'missing-system-value'), 1, reason: '${result.stderr}');
    expect('${result.stderr}', allOf(contains('native symbol open'), contains('android')));
  });

  test('lock: a native call counts only for the systems of the files that make it', () {
    final Directory dir = scanCopy();
    final File model = File('${dir.path}/support.yaml');
    model.writeAsStringSync(model.readAsStringSync().replaceFirst(
        '  native: [lib/src/os]\n',
        '  native: [lib/src/os]\n  runs_on:\n    - { files: [lib/src/os/flush.dart], systems: [ios] }\n'));
    final ProcessResult result = gate(lockArgs(), dir.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final Map<String, Object?> lock =
        jsonDecode(File('${dir.path}/support.lock.json').readAsStringSync()) as Map<String, Object?>;
    final List<Map<String, Object?>> calls =
        (lock['calls'] as List<Object?>).cast<Map<String, Object?>>();
    final Map<String, Object?> fsync =
        calls.firstWhere((Map<String, Object?> c) => c['call'] == 'native symbol fsync');
    expect(fsync['on'], <String>['ios']);

    // `check` names a new file that no entry names, without a maker's file.
    ProcessResult checked = gate(checkArgs, dir.path);
    expect('${checked.stderr}', isNot(contains('no seams.runs_on entry')));
    File('${dir.path}/lib/src/os/flush.dart').copySync('${dir.path}/lib/src/os/flush_again.dart');
    checked = gate(checkArgs, dir.path);
    expect(
        '${checked.stderr}',
        contains('ERROR stale-lock: lib/src/os/flush_again.dart: no seams.runs_on entry names it, '
            'so its calls close, fsync count for android, ios, and the lock has them for ios at most'));
  });

  group('a native call excepted by name', () {
    /// The fixture whose flush.dart looks up `__error`, which the table gives for ios only,
    /// with an exception block [exceptions] (empty for none).
    Directory errnoFixture(String exceptions) {
      final Directory dir = scanCopy();
      File('${dir.path}/lib/src/os/flush.dart').writeAsStringSync(
          "import 'dart:ffi';\n\n"
          "final DynamicLibrary _process = DynamicLibrary.process();\n\n"
          "final int Function() errno = _process\n"
          "    .lookupFunction<Int Function(), int Function()>('__error');\n");
      File('${dir.path}/native_symbols.yaml').writeAsStringSync(
          '__error:\n  since: { ios: "15.0" }\n  source:\n    ios: { page: "p", quote: "q" }\n');
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(model.readAsStringSync().replaceFirst(
          'exceptions:', 'exceptions:\n$exceptions'));
      return dir;
    }

    test('without the exception, the missing android value is a problem', () {
      final ProcessResult result = gate(lockArgs(), errnoFixture('').path);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(count(result, 'missing-system-value'), greaterThanOrEqualTo(1));
    });

    test('an exception named native.<symbol> covers the call', () {
      final ProcessResult result = gate(lockArgs(),
          errnoFixture('  - call: [native.__error]\n    how: ignored\n    why: "detected by providesSymbol"\n').path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    });
  });

  group('runs_on validation', () {
    /// The fixture with [block] under its native seam line.
    Directory withBlock(String block) {
      final Directory dir = scanCopy();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(model.readAsStringSync().replaceFirst(
          '  native: [lib/src/os]\n', '  native: [lib/src/os]\n$block'));
      return dir;
    }

    test('a pattern that matches no file is a stale-seam-entry', () {
      final ProcessResult result = gate(lockArgs(),
          withBlock('  runs_on:\n    - { files: [lib/src/os/nowhere.dart], systems: [ios] }\n').path);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(count(result, 'stale-seam-entry'), 1, reason: '${result.stderr}');
    });

    test('a system no range tracks is a runs-on-unknown-system', () {
      final ProcessResult result = gate(lockArgs(),
          withBlock('  runs_on:\n    - { files: [lib/src/os/flush.dart], systems: [windows] }\n').path);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(count(result, 'runs-on-unknown-system'), 1, reason: '${result.stderr}');
    });

    test('a file named by two entries is a runs-on-overlap', () {
      final ProcessResult result = gate(lockArgs(),
          withBlock('  runs_on:\n'
              '    - { files: [lib/src/os/flush.dart], systems: [ios] }\n'
              '    - { files: ["lib/src/os/*.dart"], systems: [android] }\n').path);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(count(result, 'runs-on-overlap'), greaterThanOrEqualTo(1), reason: '${result.stderr}');
    });
  });

  group('narrow-file-reached', () {
    /// The fixture with `flush.dart` narrowed to iOS.
    Directory narrowed() {
      final Directory dir = scanCopy();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(model.readAsStringSync().replaceFirst(
          '  native: [lib/src/os]\n',
          '  native: [lib/src/os]\n  runs_on:\n    - { files: [lib/src/os/flush.dart], systems: [ios] }\n'));
      return dir;
    }

    test('an unguarded import of a narrowed file from outside the seam is refused, naming both', () {
      final Directory dir = narrowed();
      File('${dir.path}/lib/plain.dart').writeAsStringSync(
          "import 'src/os/flush.dart';\n\nint plain() => 0;\n");
      final ProcessResult result = gate(lockArgs(), dir.path);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(count(result, 'narrow-file-reached'), greaterThanOrEqualTo(1));
      expect('${result.stderr}', allOf(contains('lib/plain.dart'), contains('lib/src/os/flush.dart')));
    });

    test('a doc comment that names a narrowed file is not a use of it', () {
      final Directory dir = narrowed();
      File('${dir.path}/lib/src/os/doc.dart').writeAsStringSync(
          "import 'flush.dart';\n\n"
          "/// Flushes like [fsync] does, on the platforms that have it.\n"
          'int documented() => 0;\n');
      final ProcessResult result = gate(lockArgs(), dir.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(count(result, 'narrow-file-reached'), 0);
    });

    test('a seam file that re-exports a narrowed file is refused, naming both', () {
      final Directory dir = narrowed();
      File('${dir.path}/lib/src/os/barrel.dart').writeAsStringSync("export 'flush.dart';\n");
      File('${dir.path}/lib/plain.dart').writeAsStringSync(
          "import 'src/os/barrel.dart';\n\nint plain() => fsync(1);\n");
      final ProcessResult result = gate(lockArgs(), dir.path);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect('${result.stderr}', allOf(contains('re-exports'), contains('lib/src/os/barrel.dart'),
          contains('lib/src/os/flush.dart')));
    });

    test('an unguarded use of a narrowed file in a selector is refused, naming both', () {
      final Directory dir = narrowed();
      File('${dir.path}/lib/src/os/selector.dart').writeAsStringSync(
          "import 'flush.dart';\n\nint fsyncAny(int fd) => fsync(fd);\n");
      final ProcessResult result = gate(lockArgs(), dir.path);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect('${result.stderr}', allOf(contains('no platform guard'), contains('lib/src/os/selector.dart')));
    });

    test('a strict guard inside the narrowed set is accepted', () {
      final Directory dir = narrowed();
      File('${dir.path}/lib/src/os/selector.dart').writeAsStringSync(
          "import 'dart:io';\n"
          "import 'flush.dart';\n\n"
          'int fsyncAny(int fd) {\n'
          '  if (Platform.isIOS) return fsync(fd);\n'
          '  return 0;\n'
          '}\n');
      final ProcessResult result = gate(lockArgs(), dir.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(count(result, 'narrow-file-reached'), 0);
    });

    test('a guard wider than the narrowed file, or one the wall cannot read, is refused', () {
      for (final String test in <String>[
        'if (Platform.isIOS || Platform.isLinux) return fsync(fd);',
        'if (!Platform.isLinux) return fsync(fd);',
      ]) {
        final Directory dir = narrowed();
        File('${dir.path}/lib/src/os/selector.dart').writeAsStringSync(
            "import 'dart:io';\n"
            "import 'flush.dart';\n\n"
            'int fsyncAny(int fd) {\n'
            '  $test\n'
            '  return 0;\n'
            '}\n');
        final ProcessResult result = gate(lockArgs(), dir.path);
        expect(result.exitCode, 1, reason: test);
        expect('${result.stderr}', contains('narrow-file-reached'), reason: test);
      }
    });
  });

  test('lock: a row that no scanned native call uses is a stale-symbol', () {
    final Directory dir = scanCopy();
    final File table = File('${dir.path}/native_symbols.yaml');
    table.writeAsStringSync('${table.readAsStringSync()}planted:\n'
        '  since: { ios: "1.0" }\n'
        '  source:\n'
        '    ios: { page: "p", quote: "q" }\n');
    final ProcessResult result = gate(lockArgs(), dir.path);
    expect(result.exitCode, 1, reason: '${result.stderr}');
    expect(count(result, 'stale-symbol'), 1);
    expect('${result.stderr}', contains('symbols.planted'));
  });

  test('check on the fixtures reports the counts and neither a stale nor a missing lock', () {
    final Directory dir = scanCopy();
    final ProcessResult result = gate(checkArgs, dir.path);
    expect(result.exitCode, 1, reason: '${result.stderr}');
    expect(count(result, 'call-above-floor'), 0);
    expect(count(result, 'no-floor'), 0);
    expect(count(result, 'stale-floor'), 0);
    expect(count(result, 'stale-lock'), 0);
    expect(count(result, 'missing-lock'), 0);
    expect(count(result, 'stale-exception'), 0);
    expect(count(result, 'call-outside-seam'), 0);
  });

  test('the floor of Firefox is the greatest first version of its calls', () {
    final Directory dir = scanCopy();
    final ProcessResult result = gate(<String>[
      'cell',
      '--model',
      'support.yaml',
      'web/test-web/firefox/linux/floor/normal/js',
    ], dir.path);
    expect(lines(result.stdout).last, 'range: version=floor is 126 of "126 and newer"');
  });

  test('an exception takes its calls out of the floor of Firefox', () {
    final Directory dir = scanCopy();
    final File model = File('${dir.path}/support.yaml');
    model.writeAsStringSync(model.readAsStringSync().replaceFirst(
        '["LockManager.*", Navigator.locks]',
        '["LockManager.*", Navigator.locks, IDBFactory.databases]'));
    final ProcessResult result = gate(<String>[
      'cell',
      '--model',
      'support.yaml',
      'web/test-web/firefox/linux/floor/normal/js',
    ], dir.path);
    expect(lines(result.stdout).last, 'range: version=floor is 19 of "19 and newer"');
  });

  test('a call in a copy of the seam is a stale-lock', () {
    final Directory dir = scanCopy();
    final File seam = File('${dir.path}/lib/src/os/flush.dart');
    seam.writeAsStringSync('${seam.readAsStringSync()}\n'
        "final Pointer<NativeFunction<Int Function(Int)>> openAddress = _process.lookup('open');\n");
    final ProcessResult result = gate(checkArgs, dir.path);
    expect(result.exitCode, 1);
    expect(count(result, 'stale-lock'), 1);
  });

  test('an import of the outside world outside the seams is a call-outside-seam', () {
    final Directory dir = scanCopy();
    final File plain = File('${dir.path}/lib/plain.dart');
    plain.writeAsStringSync("import 'dart:ffi';\n${plain.readAsStringSync()}");
    final ProcessResult result = gate(checkArgs, dir.path);
    expect(count(result, 'call-outside-seam'), 1);
    expect(result.stderr, contains('lib/plain.dart: imports dart:ffi'));
  });

  test('lock writes the golden lock and prints its path', () {
    final Directory dir = scanCopy();
    File('${dir.path}/support.lock.json').deleteSync();
    final ProcessResult result = gate(lockArgs(), dir.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(lines(result.stdout), <String>['support.lock.json']);
    expect(File('${dir.path}/support.lock.json').readAsStringSync(),
        fixture('golden/support.lock.json'));
  });

  test('lock without --bcd, when a range tracks bcd, is a usage error', () {
    final Directory dir = scanCopy();
    expect(gate(lockArgs(bcd: false), dir.path).exitCode, 2);
  });

  test('lock with a call the data lacks exits 1 and writes nothing', () {
    final Directory dir = scanCopy();
    File('${dir.path}/support.lock.json').deleteSync();
    final File seam = File('${dir.path}/lib/src/web/store.dart');
    seam.writeAsStringSync(seam.readAsStringSync().replaceFirst('cursor.continue_();', 'cursor.advance(1);'));
    final String stub = File('${dir.path}/stubs/web/lib/web.dart').readAsStringSync();
    File('${dir.path}/stubs/web/lib/web.dart').writeAsStringSync(
        stub.replaceFirst('external void continue_();', 'external void continue_();\n  external void advance(int n);'));
    final ProcessResult result = gate(lockArgs(), dir.path);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('ERROR no-data: web member IDBCursor.advance'));
    expect(File('${dir.path}/support.lock.json').existsSync(), isFalse);
  });

  test('a model with seams and no ranges keeps its lock: check is not stale-lock', () {
    final Directory dir = Directory.systemTemp.createTempSync('support_seams_');
    addTearDown(() => dir.deleteSync(recursive: true));
    writePackageConfig(dir);
    File('${dir.path}/lib/web/x.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('const int x = 1;\n');
    File('${dir.path}/cards.md').writeAsStringSync('');
    File('${dir.path}/road.md').writeAsStringSync('');
    File('${dir.path}/support.yaml').writeAsStringSync('''
lock: support.lock.json
seams:
  web: [lib/web]
${smallModel(
      extra: '''
    verdicts:
      - { at: { a: [a1, a2] }, verdict: upstream, why: fine }''',
      rows: <String>[smallRow('a1', 'b1', 'c1')],
    )}''');
    final ProcessResult locked = gate(<String>[
      'lock',
      '--model',
      'support.yaml',
      '--flutter',
      'cards.md',
      '--flutter-ref',
      'abc',
    ], dir.path);
    expect(locked.exitCode, 0, reason: '${locked.stderr}');
    writePlanTable(dir, 'support.yaml');
    final ProcessResult result = gate(checkArgs, dir.path);
    expect(count(result, 'stale-lock'), 0, reason: '${result.stderr}');
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });

  test('--bcd and --native belong to lock', () {
    final Directory dir = scanCopy();
    expect(gate(<String>[...checkArgs, '--bcd', 'bcd.json'], dir.path).exitCode, 2);
  });

  test('a missing source folder is refused with exit 2, naming it', () {
    final Directory dir = scanCopy();
    final File model = File('${dir.path}/support.yaml');
    model.writeAsStringSync('${model.readAsStringSync()}\nsource: [lib, no-such-source]\n');
    final ProcessResult result = gate(checkArgs, dir.path);
    expect(result.exitCode, 2, reason: '${result.stderr}');
    expect(result.stderr, contains('no-such-source'));
  });

  test('lock with --native naming a missing file exits 2, naming it', () {
    final Directory dir = scanCopy();
    final ProcessResult result = gate(<String>[
      'lock',
      '--model',
      'support.yaml',
      '--flutter',
      'supported-platforms.md',
      '--flutter-ref',
      '080d98a0314d1ea7de80d9d9f577a4b6feb08f2e',
      '--bcd',
      'bcd.json',
      '--system',
      'system',
      '--native',
      'no-such-native.yaml',
    ], dir.path);
    expect(result.exitCode, 2, reason: '${result.stderr}');
    expect(result.stderr, contains('no-such-native.yaml'));
  });

  test('a missing seam folder is refused even when the same files were scanned before', () {
    final Directory dir = scanCopy();
    final Directory os = Directory('${dir.path}/lib/src/os');
    for (final FileSystemEntity entity in os.listSync()) {
      if (entity is File) {
        entity.deleteSync();
      } else if (entity is Directory) {
        entity.deleteSync(recursive: true);
      }
    }
    final ProcessResult seeded = gate(checkArgs, dir.path);
    expect(seeded.exitCode, anyOf(0, 1), reason: '${seeded.stderr}');
    os.deleteSync(recursive: true);
    final ProcessResult result = gate(checkArgs, dir.path);
    expect(result.exitCode, 2, reason: '${result.stderr}');
    expect(result.stderr, contains('lib/src/os'));
  });

  test('support_matrix.dart and lib/src/ never import the analyzer', () {
    final List<File> files = <File>[
      File('bin/support_matrix.dart'),
      for (final FileSystemEntity e in Directory('lib/src').listSync())
        if (e is File && e.path.endsWith('.dart')) e,
    ];
    expect(files, isNotEmpty);
    for (final File file in files) {
      final List<String> imports = file
          .readAsLinesSync()
          .where((String l) => RegExp(r'^\s*(import|export)\s').hasMatch(l))
          .toList();
      for (final String line in imports) {
        expect(line, isNot(contains('package:analyzer')), reason: file.path);
      }
    }
  });
}
