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
