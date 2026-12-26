/// Runs the tool's entry on a copy of a fixture package, as a package does.
library;

import 'dart:io';

import 'package:test/test.dart';

/// The folder of the fixture packages and of their expected output.
const String fixtures = 'test/fixtures';

/// Copies the package [fixture] into a git repository of its own.
Directory copyFixture(String fixture) {
  final copy = Directory.systemTemp.createTempSync('doc_samples_');
  addTearDown(() => copy.deleteSync(recursive: true));
  final source = Directory('$fixtures/$fixture');
  for (final file in source.listSync(recursive: true).whereType<File>()) {
    final path = file.path.substring(source.path.length + 1);
    final target = File('${copy.path}/$path');
    target.parent.createSync(recursive: true);
    file.copySync(target.path);
  }
  git(copy, ['init', '-q']);
  git(copy, ['add', '-A']);
  return copy;
}

void git(Directory package, List<String> args) {
  final result = Process.runSync('git', args, workingDirectory: package.path);
  expect(result.exitCode, 0, reason: '${result.stderr}');
}

/// Runs `doc_samples.sh` with [args] in [package].
ProcessResult runTool(Directory package, List<String> args) => Process.runSync(
  'bash',
  [File('doc_samples.sh').absolute.path, ...args],
  workingDirectory: package.path,
  environment: {
    'DART': Platform.environment['DART'] ?? Platform.resolvedExecutable,
  },
);

/// Runs the commands of `<name>.expected.txt` in one copy of the fixture
/// [name] and compares everything they print, and their exit codes.
///
/// Each command stands in the file as `$ <arguments>`, its output under it and
/// `exit <code>` at the end.
Directory expectTranscript(String name) {
  final package = copyFixture(name);
  final expected = File('$fixtures/$name.expected.txt').readAsStringSync();
  final actual = StringBuffer();
  for (final line in expected.split('\n')) {
    if (!line.startsWith(r'$ ')) continue;
    final result = runTool(package, line.substring(2).split(' '));
    actual
      ..writeln(line)
      ..write(result.stdout)
      ..write(result.stderr)
      ..writeln('exit ${result.exitCode}');
  }
  expect(actual.toString(), expected);
  return package;
}
