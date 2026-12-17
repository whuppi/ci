@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'helpers.dart';

final String script = File('bin/support_matrix.dart').absolute.path;

ProcessResult gate(List<String> args, String cwd) => Process.runSync(
      Platform.resolvedExecutable,
      <String>[script, ...args],
      workingDirectory: cwd,
    );

const List<String> lockArgs = <String>[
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
  'native_symbols.yaml',
];

/// A copy of the fixtures with its lock deleted, so a lock written is seen.
Directory freshCopy({bool config = true}) {
  final Directory dir = scanCopy();
  File('${dir.path}/support.lock.json').deleteSync();
  if (!config) {
    File('${dir.path}/.dart_tool/package_config.json').deleteSync();
  }
  return dir;
}

/// The scan results kept under the copy's `.dart_tool/support_matrix`.
List<FileSystemEntity> scansKept(Directory dir) {
  final Directory folder = Directory('${dir.path}/.dart_tool/support_matrix');
  if (!folder.existsSync()) {
    return <FileSystemEntity>[];
  }
  return folder
      .listSync()
      .where((FileSystemEntity e) => e.path.contains('/scan-') && e.path.endsWith('.txt'))
      .toList();
}

void main() {
  test('a folder with no package configuration fails the scan, naming the file', () {
    final Directory dir = freshCopy(config: false);
    final ProcessResult result = gate(lockArgs, dir.path);
    expect(result.exitCode, isNot(0), reason: '${result.stdout}');
    expect(result.stderr, contains('.dart_tool/package_config.json'));
    expect(result.stderr, contains('pub get'));
    expect(File('${dir.path}/support.lock.json').existsSync(), isFalse);
    expect(scansKept(dir), isEmpty);
  });

  test('a failed scan leaves nothing for a later good run to read', () {
    final Directory dir = freshCopy(config: false);
    expect(gate(lockArgs, dir.path).exitCode, isNot(0));
    writePackageConfig(dir);
    final ProcessResult result = gate(lockArgs, dir.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(File('${dir.path}/support.lock.json').readAsStringSync(),
        fixture('golden/support.lock.json'));
    expect(scansKept(dir), hasLength(1));
  });

  test('a resolved fixture still gives the golden lock', () {
    final Directory dir = freshCopy();
    final ProcessResult result = gate(lockArgs, dir.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(File('${dir.path}/support.lock.json').readAsStringSync(),
        fixture('golden/support.lock.json'));
  });

  test('a seam with imports, an export and a part that do not resolve fails, one line each', () {
    final Directory dir = freshCopy();
    final File seam = File('${dir.path}/lib/src/web/store.dart');
    seam.writeAsStringSync("import 'package:missing/a.dart';\n"
        "export 'gone.dart';\n"
        "part 'gone_part.dart';\n"
        '${seam.readAsStringSync()}');
    final ProcessResult result = gate(lockArgs, dir.path);
    expect(result.exitCode, isNot(0), reason: '${result.stdout}');
    final String err = '${result.stderr}';
    expect(err, contains("lib/src/web/store.dart:1: cannot resolve 'package:missing/a.dart'"));
    expect(err, contains("lib/src/web/store.dart:2: cannot resolve 'gone.dart'"));
    expect(err, contains("lib/src/web/store.dart:3: cannot resolve 'gone_part.dart'"));
    expect(File('${dir.path}/support.lock.json').existsSync(), isFalse);
    expect(scansKept(dir), isEmpty);
  });
}
