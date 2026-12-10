@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import '../src/scan_cache.dart';
import 'helpers.dart';

final String script = File('support_gate.dart').absolute.path;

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
  final Directory folder = Directory('${dir.path}/.dart_tool/support');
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
      expect(snapshotPath(missing), isNot(snapshotPath(key(version: 'x'))));
      expect(snapshotPath(missing), endsWith('scan-$missing.dill'));
    });
  });

  group('snapshot', () {
    List<File> dills(Directory dir) {
      final Directory folder = Directory('${dir.path}/.dart_tool/support');
      if (!folder.existsSync()) {
        return <File>[];
      }
      return <File>[
        for (final FileSystemEntity entity in folder.listSync())
          if (entity is File && entity.path.endsWith('.dill')) entity,
      ];
    }

    test('check keeps exactly one, and a second check without the scan reuses it', () {
      final Directory dir = scanCopy();
      expect(gate(checkArgs, dir.path).exitCode, anyOf(0, 1));
      final List<File> first = dills(dir);
      expect(first, hasLength(1));
      final DateTime made = first.single.lastModifiedSync();

      for (final File file in cached(dir)) {
        file.deleteSync();
      }
      expect(gate(checkArgs, dir.path).exitCode, anyOf(0, 1));
      final List<File> second = dills(dir);
      expect(second, hasLength(1));
      expect(second.single.path, first.single.path);
      expect(second.single.lastModifiedSync(), made);
      expect(cached(dir), hasLength(1));
    });

    test('a stale snapshot is deleted when another one is made', () {
      final Directory dir = scanCopy();
      File('${dir.path}/.dart_tool/support/scan-0000.dill')
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
      File('${dir.path}/.dart_tool/support/scan-0000.txt')
          .writeAsStringSync('web type URL\n');
      gate(checkArgs, dir.path);
      final List<File> files = dills(dir);
      expect(files, hasLength(1));
      expect(files.single.path, isNot(endsWith('scan-0000.dill')));
    });

    test('--no-cache writes no snapshot', () {
      final Directory dir = scanCopy();
      final ProcessResult result =
          gate(<String>[...checkArgs, '--no-cache'], dir.path);
      expect(count(result, 'stale-lock'), 0, reason: '${result.stderr}');
      expect(dills(dir), isEmpty);
    });

    test('a scanner that does not compile is run from source, and says so', () {
      final Directory tool = Directory.systemTemp.createTempSync('support_broken_');
      addTearDown(() => tool.deleteSync(recursive: true));
      final Directory here = Directory('.').absolute;
      for (final String name in <String>['support_gate.dart', 'pubspec.yaml', 'pubspec.lock']) {
        File('${here.path}/$name').copySync('${tool.path}/$name');
      }
      copyTree(Directory('${here.path}/src'), Directory('${tool.path}/src'));
      Directory('${tool.path}/.dart_tool').createSync();
      File('${here.path}/.dart_tool/package_config.json')
          .copySync('${tool.path}/.dart_tool/package_config.json');
      File('${tool.path}/scan.dart').writeAsStringSync('void main() { missing(; }\n');
      final Directory dir = scanCopy();
      final ProcessResult result = Process.runSync(
        Platform.resolvedExecutable,
        <String>['${tool.path}/support_gate.dart', ...checkArgs],
        workingDirectory: dir.path,
      );
      expect('${result.stderr}', contains('the scanner did not compile; it runs from source'));
      expect('${result.stderr}', contains('the scanner failed'));
      expect(dills(dir), isEmpty);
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
      expect(lines(files.single.readAsStringSync()),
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
      file.writeAsStringSync(
          <String>[for (final String l in all.take(all.length - 1)) '$l\n'].join());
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
