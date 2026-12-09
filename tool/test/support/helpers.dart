/// Shared loading and a small model for the support gate's tests.
library;

import 'dart:io';

import '../../support/src/lock.dart';
import '../../support/src/model.dart';
import '../../support/src/rows.dart';
import '../../support/src/types.dart';

/// The folder of the copied fixtures, relative to the package root `tool/`.
const String fixtureDir = 'test/support/fixtures';

/// The text of a fixture file.
String fixture(String name) => File('$fixtureDir/$name').readAsStringSync();

/// The text of the golden file [name], such as `matrix`.
String golden(String name) => fixture('golden/$name.txt');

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
