import 'dart:io';

import 'package:test/test.dart';

import 'helpers.dart';

ProcessResult run(String dir, List<String> args) => Process.runSync(
      Platform.resolvedExecutable,
      <String>[File('bin/support_matrix.dart').absolute.path, ...args],
      workingDirectory: dir,
    );

void main() {
  test('plan prints the plan table that write writes, and writes no file', () {
    final Directory dir = Directory.systemTemp.createTempSync('support_plan_');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/m.yaml').writeAsStringSync(
        smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')]));

    final ProcessResult planned = run(dir.path, <String>['plan', '--model', 'm.yaml']);
    expect(planned.exitCode, 0, reason: '${planned.stderr}');
    expect(planned.stdout, contains('"id": "rows-base"'));
    expect(File('${dir.path}/tool/support.plan.json').existsSync(), isFalse,
        reason: 'plan prints the table and writes nothing');

    final ProcessResult written = run(dir.path, <String>['write', '--model', 'm.yaml']);
    expect(written.exitCode, 0, reason: '${written.stderr}');
    expect(planned.stdout,
        File('${dir.path}/tool/support.plan.json').readAsStringSync());
  });
}
