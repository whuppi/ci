/// Shared loading and a small model for the support gate's tests.
library;

import 'dart:io';

import 'package:test/test.dart';

import '../src/lock.dart';
import '../src/model.dart';
import '../src/rows.dart';
import '../src/scan_cache.dart';
import '../src/types.dart';

/// The folder of the copied fixtures, relative to the package root `tool/support/`.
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
/// through: the fixture package and the stand-in for `package:web`.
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

/// The kernel snapshot of the scanner that every test shares, compiled at most
/// once per run, the first time it is asked for.
///
/// It lives under `.dart_tool/support_test/`, named by the scanner's key, and
/// is made by compiling to a temporary name and renaming, so test files that
/// ask at the same moment each end with a whole file.
String scannerSnapshot() {
  final String scanner = File('scan.dart').absolute.path;
  final String key = snapshotKey(scanner, 'pubspec.lock', Platform.version);
  final File snapshot =
      File('${Directory('.dart_tool/support_test').absolute.path}/scan-$key.dill');
  if (!snapshot.existsSync()) {
    snapshot.parent.createSync(recursive: true);
    final File temporary = File('${snapshot.path}.$pid.tmp');
    final ProcessResult result = Process.runSync(
      Platform.resolvedExecutable,
      <String>['compile', 'kernel', scanner, '-o', temporary.path],
    );
    if (result.exitCode != 0) {
      fail('the scanner did not compile: ${result.stdout}${result.stderr}');
    }
    temporary.renameSync(snapshot.path);
  }
  return snapshot.path;
}

/// The fixture model.
Model fixtureModel() => parseModel(fixture('support.yaml'));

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
  String checks = '  t: { kind: pkg, label: T, world: w, timeout: 5 }',
  String runners = '  m1: { label: here, at: { where: here } }',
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
    '{ cell: w/t/$a/$b/$c, runner: $runner, timeout: 5 }';
