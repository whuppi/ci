/// Shared loading and a small model for the support gate's tests.
library;

import 'dart:io';

import '../../support/src/model.dart';
import '../../support/src/rows.dart';
import '../../support/src/types.dart';

/// The folder of the copied fixtures, relative to the package root `tool/`.
const String fixtureDir = 'test/support/fixtures';

/// The text of a fixture file.
String fixture(String name) => File('$fixtureDir/$name').readAsStringSync();

/// The fixture model.
Model fixtureModel() => parseModel(fixture('support.yaml'));

/// The fixture workflow's rows.
List<Row> fixtureRows() => parseRows(fixture('full-test.yml'));

/// The roadmap text of the fixtures.
String fixtureRoadmap() => fixture('docs/CAPABILITY_ROADMAP.md');

/// The fixture world named [name].
World fixtureWorld(String name) =>
    fixtureModel().worlds.firstWhere((World w) => w.name == name);

/// A model with one machine and one world, written from its pieces.
///
/// [factors] is the YAML body of the world's `factors:` map and [extra] more
/// world keys (`never:`, `verdicts:` and so on); both come already indented.
String smallModel({
  String factors = '''
      a: { values: [a1, a2], from: "arg A" }
      b: { values: [b1, b2], from: "arg B" }
      c: { values: [c1, c2], from: "arg C" }''',
  String extra = '',
}) {
  return '''
roadmap: road.md
machines:
  m1: { where: here }
worlds:
  w:
    runs: [t]
    factors:
$factors
$extra
''';
}

/// A workflow with rows written as flow maps, one per list entry.
String smallWorkflow(List<String> rows) {
  final StringBuffer out = StringBuffer('''
jobs:
  j:
    strategy:
      matrix:
        include:
''');
  for (final String row in rows) {
    out.writeln('          - $row');
  }
  return out.toString();
}
