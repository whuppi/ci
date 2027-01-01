@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'helpers.dart';

final String script = File('bin/support_matrix.dart').absolute.path;

/// A copy of the release fixture laid out as a package, deleted when the test ends.
Directory releasePackage() {
  final Directory dir = Directory.systemTemp.createTempSync('support_release_');
  addTearDown(() => dir.deleteSync(recursive: true));
  Directory('${dir.path}/.github/workflows').createSync(recursive: true);
  Directory('${dir.path}/tool').createSync();
  File('${dir.path}/support.yaml').writeAsStringSync(fixture('release/support.yaml'));
  for (final String name in <String>['checks.yml', 'release.yml']) {
    File('${dir.path}/.github/workflows/$name')
        .writeAsStringSync(fixture('release/$name'));
  }
  File('${dir.path}/pubspec.yaml').writeAsStringSync('name: fixture\n');
  File('${dir.path}/Makefile').writeAsStringSync(
      'compile-macos compile-ios compile-linux accept:\n\ttrue\n');
  return dir;
}

ProcessResult gate(Directory dir, String command) => Process.runSync(
      Platform.resolvedExecutable,
      <String>[script, command, '--model', 'support.yaml'],
      workingDirectory: dir.path,
    );

String released(Directory dir) =>
    File('${dir.path}/.github/workflows/release.yml').readAsStringSync();

/// The release's matrix lines that start `- { name: "<start>`.
Iterable<String> lines(String text, String start) => text
    .split('\n')
    .where((String line) => line.trimLeft().startsWith('- { name: "$start'));

void main() {
  test('write puts the rows of the checks in the release as the golden file has them',
      () {
    final Directory dir = releasePackage();
    final ProcessResult written = gate(dir, 'write');
    expect(written.exitCode, 0, reason: '${written.stdout}${written.stderr}');
    expect(released(dir), fixture('golden/release.yml'));
    final ProcessResult checked = gate(dir, 'check');
    expect(checked.exitCode, 0, reason: '${checked.stdout}${checked.stderr}');
  });

  test('every release row builds with no cache, and a Mac row carries the switch',
      () {
    final Directory dir = releasePackage();
    gate(dir, 'write');
    final String text = released(dir);
    final List<String> rows = <String>[
      ...lines(text, 'compile'),
      ...lines(text, 'accept'),
    ];
    expect(rows, hasLength(7));
    for (final String row in rows) {
      expect(row, contains('cache: "off"'), reason: row);
    }
    final List<String> macs =
        rows.where((String row) => row.contains('label: "macos-15"')).toList();
    expect(macs, hasLength(5));
    for (final String row in macs) {
      expect(row, contains("['macos-15>mac-15']"), reason: row);
      expect(row, contains('virtual_mac: '), reason: row);
    }
  });

  test('a check that runs in the release alone has no job in the checks', () {
    final Directory dir = releasePackage();
    gate(dir, 'write');
    final String checks =
        File('${dir.path}/.github/workflows/checks.yml').readAsStringSync();
    expect(checks, contains('make: compile-macos'));
    expect(checks, isNot(contains('make: accept')));
  });

  test('a check with at_release and no block in a release workflow is refused', () {
    final Directory dir = releasePackage();
    final File release = File('${dir.path}/.github/workflows/release.yml');
    release.writeAsStringSync(release
        .readAsStringSync()
        .replaceAll('          # support:begin release-accept\n', '')
        .replaceAll('          # support:end release-accept\n', ''));
    final ProcessResult result = gate(dir, 'write');
    expect(result.exitCode, isNot(0));
    expect('${result.stderr}',
        contains('ERROR bad-release-block: checks.accept states at_release'));
  });

  test('release rows without the plan job\'s labels are refused', () {
    final Directory dir = releasePackage();
    final File release = File('${dir.path}/.github/workflows/release.yml');
    release.writeAsStringSync(release
        .readAsStringSync()
        .replaceAll('          # support:begin runner-labels\n', '')
        .replaceAll('          # support:end runner-labels\n', ''));
    final ProcessResult result = gate(dir, 'write');
    expect(result.exitCode, isNot(0));
    expect('${result.stderr}', contains('holds release rows and no runner-labels block'));
  });

  test('an at_release other than also or only is refused', () {
    final Directory dir = releasePackage();
    final File model = File('${dir.path}/support.yaml');
    model.writeAsStringSync(
        model.readAsStringSync().replaceAll('at_release: only', 'at_release: never'));
    final ProcessResult result = gate(dir, 'check');
    expect(result.exitCode, isNot(0));
    expect('${result.stderr}', contains('"never" is not also or only'));
  });
}
