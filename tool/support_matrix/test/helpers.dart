/// Shared loading and a small model for the support gate's tests.
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/places.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/scan_cache.dart';
import 'package:support_matrix/src/types.dart';

/// Writes the plan table of [model] in [dir] with the tool's own `plan`
/// command, the text `write` would put in `tool/support.plan.json`. A copy
/// whose verdicts have problems still gets its table, since `write` refuses
/// while any problem stands.
void writePlanTable(Directory dir, String model) {
  final ProcessResult result = Process.runSync(
    Platform.resolvedExecutable,
    <String>[File('bin/support_matrix.dart').absolute.path, 'plan', '--model', model],
    workingDirectory: dir.path,
  );
  if (result.exitCode != 0) {
    throw StateError('plan of $model failed: ${result.stderr}');
  }
  final File file = File('${dir.path}/tool/support.plan.json');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(result.stdout as String);
}

/// The folder of the copied fixtures, relative to the package root `tool/support_matrix/`.
const String fixtureDir = 'test/fixtures';

/// The text of a fixture file.
String fixture(String name) => File('$fixtureDir/$name').readAsStringSync();

/// The text of the golden file [name], such as `matrix`.
String golden(String name) => fixture('golden/$name.txt');

/// Copies the folder [from] into [to], files and folders alike.
void copyTree(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final FileSystemEntity entity in from.listSync()) {
    final String name = entity.uri.pathSegments.where((String s) => s.isNotEmpty).last;
    if (entity is Directory) {
      copyTree(entity, Directory('${to.path}/$name'));
    } else if (entity is File) {
      entity.copySync('${to.path}/$name');
    }
  }
}

/// Writes the package configuration the scanner resolves the fixture's code
/// through: the fixture package and the stub of `package:web`.
void writePackageConfig(Directory dir) {
  final File file = File('${dir.path}/.dart_tool/package_config.json');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync('''
{
  "configVersion": 2,
  "packages": [
    {"name": "fixture", "rootUri": "../", "packageUri": "lib/", "languageVersion": "3.11"},
    {"name": "web", "rootUri": "../stubs/web", "packageUri": "lib/", "languageVersion": "3.11"}
  ]
}
''');
}

/// A temporary copy of the whole fixtures with its package configuration,
/// deleted when the test ends.
Directory scanCopy() {
  final Directory dir = Directory.systemTemp.createTempSync('support_scan_');
  addTearDown(() => dir.deleteSync(recursive: true));
  copyTree(Directory(fixtureDir), dir);
  writePackageConfig(dir);
  return dir;
}

/// The kernel snapshot of the scanner that the tool and every test share,
/// compiled when it is missing.
///
/// It is the file the tool itself keeps beside `scan.dart`, made by the same
/// function, which compiles to a temporary name and renames, so test files
/// that ask at the same moment each end with a whole file.
String scannerSnapshot() {
  final String scanner = File('bin/scan.dart').absolute.path;
  final String key = snapshotKey(
    scanner,
    File('pubspec.lock').absolute.path,
    Platform.version,
  );
  final String snapshot = snapshotPath(toolFolder(scanner), key);
  if (!File(snapshot).existsSync()) {
    final String? failure = compileSnapshot(scanner, key);
    if (failure != null) {
      fail('the scanner did not compile: $failure');
    }
  }
  return snapshot;
}

/// The fixture model.
Model fixtureModel() =>
    parseModel(fixture('support.yaml'), places: readPlaces('data/places.json'));

/// The fixture's lock.
Lock fixtureLock() => decodeLock(fixture('support.lock.json'));

/// The fixture's derived rows.
List<RunRow> fixtureRows() => deriveRows(fixtureModel(), fixtureLock()).rows;

/// The roadmap text of the fixtures.
String fixtureRoadmap() => fixture('docs/CAPABILITY_ROADMAP.md');

/// The fixture world named [name].
World fixtureWorld(String name) =>
    fixtureModel().worlds.firstWhere((World w) => w.name == name);

/// A model with one runner, one check and one world `w`, written from its
/// pieces.
///
/// [factors] is the YAML body of the world's factors after `check`, [extra]
/// more world keys (`never:`, `verdicts:` and so on), [rows] the entries of
/// the top-level `rows:` list; all come already indented. [checks] and
/// [runners] replace the default maps' bodies.
String smallModel({
  String factors = '''
      a: { arg: A, values: [a1, a2] }
      b: { arg: B, values: [b1, b2] }
      c: { arg: C, values: [c1, c2] }''',
  String extra = '',
  List<String> rows = const <String>[],
  String checks =
      '  t: { group: pkg, title: T, world: w, kind: test, subject: product, timeout_minutes: 5 }',
  String runners = '  m1: { title: here, at: { where: here } }',
}) {
  return '''
roadmap: road.md
runners:
$runners
checks:
$checks
worlds:
  w:
    factors:
      check: { from: check }
$factors
$extra
rows:${rows.isEmpty ? ' []' : '\n${rows.map((String r) => '  - $r').join('\n')}'}
''';
}

/// A row spec on the small model's cell for the values [a], [b] and [c].
String smallRow(String a, String b, String c, {String runner = 'm1'}) =>
    '{ cell: w/t/$a/$b/$c, runner: $runner, timeout_minutes: 5 }';
