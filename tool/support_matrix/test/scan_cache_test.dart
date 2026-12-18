@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/scan_cache.dart';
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

List<File> cached(Directory dir) {
  final Directory folder = Directory('${dir.path}/.dart_tool/support_matrix');
  if (!folder.existsSync()) {
    return <File>[];
  }
  return <File>[
    for (final FileSystemEntity entity in folder.listSync())
      if (entity is File &&
          entity.path.contains('/scan-') &&
          entity.path.endsWith('.txt'))
        entity,
  ];
}

void main() {
  group('scanKey', () {
    late Directory dir;
    late String base;

    // The key reads paths relative to the current directory, which is shared
    // by every test running in the process, so the tree sits under it.
    setUp(() {
      final Directory parent = Directory('.dart_tool')
        ..createSync(recursive: true);
      dir = parent.createTempSync('scan_key_');
      base = '.dart_tool/${dir.uri.pathSegments.where((String s) => s.isNotEmpty).last}';
      File('${dir.path}/lib/a/x.dart').createSync(recursive: true);
      File('${dir.path}/lib/a/x.dart').writeAsStringSync('var x = 1;\n');
      File('${dir.path}/lib/b/y.dart').createSync(recursive: true);
      File('${dir.path}/lib/b/y.dart').writeAsStringSync('var y = 2;\n');
      File('${dir.path}/lib/b/notes.txt').writeAsStringSync('not dart\n');
      File('${dir.path}/other/z.dart').createSync(recursive: true);
      File('${dir.path}/other/z.dart').writeAsStringSync('var z = 3;\n');
      File('${dir.path}/config.json').writeAsStringSync('{}\n');
      File('${dir.path}/scan.dart').writeAsStringSync('void main() {}\n');
    });

    tearDown(() => dir.deleteSync(recursive: true));

    String key([List<String>? folders]) => scanKey(
          <String>[for (final String f in folders ?? <String>['lib/a', 'lib/b']) '$base/$f'],
          '$base/config.json',
          '$base/scan.dart',
        );

    test('the same tree gives the same key, in any order of the folders', () {
      expect(key(), key());
      expect(key(), key(<String>['lib/b', 'lib/a']));
      expect(key(), matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('one byte of a seam file, the configuration or the scanner changes it', () {
      final String before = key();
      final File seam = File('${dir.path}/lib/a/x.dart');
      seam.writeAsStringSync('var x = 2;\n');
      final String seamKey = key();
      expect(seamKey, isNot(before));
      seam.writeAsStringSync('var x = 1;\n');
      expect(key(), before);

      File('${dir.path}/config.json').writeAsStringSync('{ }\n');
      final String configKey = key();
      expect(configKey, isNot(before));
      File('${dir.path}/config.json').writeAsStringSync('{}\n');

      File('${dir.path}/scan.dart').writeAsStringSync('void main() { }\n');
      final String scannerKey = key();
      expect(scannerKey, isNot(before));
      expect(<String>{before, seamKey, configKey, scannerKey}.length, 4);
    });

    test('a file outside the folders and a file that is not Dart do not change it', () {
      final String before = key();
      File('${dir.path}/other/z.dart').writeAsStringSync('var z = 4;\n');
      File('${dir.path}/lib/b/notes.txt').writeAsStringSync('changed\n');
      expect(key(), before);
    });

    test('a missing package configuration is an empty one', () {
      expect(
          scanKey(<String>['$base/lib/a'], '$base/missing.json', '$base/scan.dart'),
          isNotEmpty);
    });

    test('a missing folder is refused, naming it', () {
      expect(
          () => scanKey(<String>['$base/no-such-folder'], '$base/config.json', '$base/scan.dart'),
          throwsA(isA<FileSystemException>()
              .having((FileSystemException e) => e.path, 'path', contains('no-such-folder'))));
    });
  });

  group('snapshotKey', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('snapshot_key_');
      File('${dir.path}/scan.dart').writeAsStringSync('void main() {}\n');
      File('${dir.path}/pubspec.lock').writeAsStringSync('packages: {}\n');
    });

    tearDown(() => dir.deleteSync(recursive: true));

    String key({String version = '3.50.1 (stable)'}) =>
        snapshotKey('${dir.path}/scan.dart', '${dir.path}/pubspec.lock', version);

    test('each of the scanner, the lock and the version changes it', () {
      final String before = key();
      expect(before, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(key(), before);
      expect(key(version: '3.51.0 (stable)'), isNot(before));

      File('${dir.path}/pubspec.lock').writeAsStringSync('packages: { }\n');
      final String lockKey = key();
      expect(lockKey, isNot(before));

      File('${dir.path}/scan.dart').writeAsStringSync('void main() { }\n');
      final String scannerKey = key();
      expect(scannerKey, isNot(lockKey));
      expect(scannerKey, isNot(before));
    });

    test('a missing lock is an empty one, and the key names a different file', () {
      File('${dir.path}/pubspec.lock').deleteSync();
      final String missing = key();
      expect(missing, matches(RegExp(r'^[0-9a-f]{64}$')));
      File('${dir.path}/pubspec.lock').writeAsStringSync('');
      expect(key(), missing);
      expect(snapshotPath(dir.path, missing),
          isNot(snapshotPath(dir.path, key(version: 'x'))));
      expect(snapshotPath(dir.path, missing),
          '${dir.path}/.dart_tool/support_matrix/scan-$missing.dill');
    });
  });

  group('snapshot', () {
    List<File> dills(String folder) {
      final Directory dir = Directory('$folder/.dart_tool/support_matrix');
      if (!dir.existsSync()) {
        return <File>[];
      }
      return <File>[
        for (final FileSystemEntity entity in dir.listSync())
          if (entity is File && entity.path.endsWith('.dill')) entity,
      ];
    }

    /// A copy of the tool package in a temporary folder, with its own
    /// snapshot folder, so a test that breaks or deletes snapshots never
    /// touches the one the other test files share. [scanner] replaces
    /// `scan.dart` when given.
    Directory toolCopy({String? scanner}) {
      final Directory tool = Directory.systemTemp.createTempSync('support_tool_');
      addTearDown(() => tool.deleteSync(recursive: true));
      final String here = Directory('.').absolute.path;
      Directory('${tool.path}/bin').createSync();
      for (final String name in <String>[
        'bin/support_matrix.dart',
        'bin/scan.dart',
        'pubspec.yaml',
        'pubspec.lock',
      ]) {
        File('$here/$name').copySync('${tool.path}/$name');
      }
      copyTree(Directory('$here/lib'), Directory('${tool.path}/lib'));
      copyTree(Directory('$here/data'), Directory('${tool.path}/data'));
      Directory('${tool.path}/.dart_tool').createSync();
      File('$here/.dart_tool/package_config.json')
          .copySync('${tool.path}/.dart_tool/package_config.json');
      if (scanner != null) {
        File('${tool.path}/bin/scan.dart').writeAsStringSync(scanner);
      }
      return tool;
    }

    ProcessResult gateFrom(Directory tool, List<String> args, String cwd) =>
        Process.runSync(
          Platform.resolvedExecutable,
          <String>['${tool.path}/bin/support_matrix.dart', ...args],
          workingDirectory: cwd,
        );

    test('two copies share the one snapshot beside the tool', () {
      final Directory toolHere = Directory('.').absolute;
      final Directory first = scanCopy();
      expect(gate(checkArgs, first.path).exitCode, anyOf(0, 1));
      final List<File> made = dills(toolHere.path);
      expect(made, hasLength(1));
      final DateTime stamp = made.single.lastModifiedSync();

      final Directory second = scanCopy();
      expect(gate(checkArgs, second.path).exitCode, anyOf(0, 1));
      final List<File> after = dills(toolHere.path);
      expect(after, hasLength(1));
      expect(after.single.path, made.single.path);
      expect(after.single.lastModifiedSync(), stamp);
      for (final Directory copy in <Directory>[first, second]) {
        expect(dills(copy.path), isEmpty);
        expect(cached(copy), hasLength(1));
      }
    });

    test('a check without the cached scan reuses the snapshot', () {
      final Directory dir = scanCopy();
      expect(gate(checkArgs, dir.path).exitCode, anyOf(0, 1));
      final File snapshot = dills(Directory('.').absolute.path).single;
      final DateTime made = snapshot.lastModifiedSync();
      for (final File file in cached(dir)) {
        file.deleteSync();
      }
      expect(gate(checkArgs, dir.path).exitCode, anyOf(0, 1));
      expect(snapshot.lastModifiedSync(), made);
      expect(cached(dir), hasLength(1));
    });

    test('a stale snapshot is deleted when another one is made, and a scan is kept', () {
      final Directory tool = toolCopy();
      final Directory dir = scanCopy();
      File('${tool.path}/.dart_tool/support_matrix/scan-0000.dill')
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
      File('${dir.path}/.dart_tool/support_matrix/scan-0000.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('web type URL\n');
      gateFrom(tool, checkArgs, dir.path);
      final List<File> files = dills(tool.path);
      expect(files, hasLength(1));
      expect(files.single.path, isNot(endsWith('scan-0000.dill')));
      expect(File('${dir.path}/.dart_tool/support_matrix/scan-0000.txt').existsSync(), isFalse);
      expect(cached(dir), hasLength(1));
    });

    test('--no-cache writes no snapshot', () {
      final Directory tool = toolCopy();
      final Directory dir = scanCopy();
      final ProcessResult result =
          gateFrom(tool, <String>[...checkArgs, '--no-cache'], dir.path);
      expect(count(result, 'stale-lock'), 0, reason: '${result.stderr}');
      expect(dills(tool.path), isEmpty);
      expect(dills(dir.path), isEmpty);
    });

    test('a scanner that does not compile is run from source, and says so', () {
      final Directory tool = toolCopy(scanner: 'void main() { missing(; }\n');
      final Directory dir = scanCopy();
      final ProcessResult result = gateFrom(tool, checkArgs, dir.path);
      expect('${result.stderr}', contains('the scanner did not compile; it runs from source'));
      expect('${result.stderr}', contains('the scanner failed'));
      expect(dills(tool.path), isEmpty);
      expect(dills(dir.path), isEmpty);
    });
  });

  group('check', () {
    test('writes exactly one scan, with the lines of the golden calls', () {
      final Directory dir = scanCopy();
      final Stopwatch first = Stopwatch()..start();
      final ProcessResult result = gate(checkArgs, dir.path);
      first.stop();
      expect(count(result, 'stale-lock'), 0, reason: '${result.stderr}');
      final List<File> files = cached(dir);
      expect(files, hasLength(1));
      expect(
          lines(files.single.readAsStringSync()).where((String l) => !isFactLine(l)),
          lines(fixture('golden/calls.txt')));

      final Stopwatch second = Stopwatch()..start();
      gate(checkArgs, dir.path);
      second.stop();
      stderr.writeln('first check ${first.elapsed.inMilliseconds / 1000}s, '
          'second check ${second.elapsed.inMilliseconds / 1000}s');
    });

    test('reads the cache, and --no-cache does not', () {
      final Directory dir = scanCopy();
      gate(checkArgs, dir.path);
      final File file = cached(dir).single;
      final List<String> all = lines(file.readAsStringSync());
      final int lastCall = all.lastIndexWhere((String l) => !isFactLine(l));
      file.writeAsStringSync(<String>[
        for (int i = 0; i < all.length; i++)
          if (i != lastCall) '${all[i]}\n',
      ].join());
      final ProcessResult believed = gate(checkArgs, dir.path);
      expect(count(believed, 'stale-lock'), 1, reason: '${believed.stderr}');
      final ProcessResult fresh =
          gate(<String>[...checkArgs, '--no-cache'], dir.path);
      expect(count(fresh, 'stale-lock'), 0, reason: '${fresh.stderr}');
    });

    test('an edit of a seam file writes a new key and deletes the old one', () {
      final Directory dir = scanCopy();
      gate(checkArgs, dir.path);
      final String oldName = cached(dir).single.path;
      final File seam = File('${dir.path}/lib/src/os/flush.dart');
      seam.writeAsStringSync('${seam.readAsStringSync()}\n');
      gate(checkArgs, dir.path);
      final List<File> files = cached(dir);
      expect(files, hasLength(1));
      expect(files.single.path, isNot(oldName));
      expect(File(oldName).existsSync(), isFalse);
    });
  });
}
