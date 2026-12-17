import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// The fixture model with [block] written under its `seams:` native line.
Model withRunsOn(String block) => parseModel(fixture('support.yaml').replaceFirst(
      '  native: [lib/src/os]\n',
      '  native: [lib/src/os]\n$block',
    ));

void main() {
  test('runs_on reads each entry: its files and its systems', () {
    final Model model = withRunsOn(
      '  runs_on:\n'
      '    - { files: [lib/src/os/win.dart], systems: [windows] }\n'
      '    - { files: ["lib/src/os/posix_*.dart"], systems: [android, linux] }\n',
    );
    expect(model.seams!.runsOn.length, 2);
    expect(model.seams!.runsOn.first.files, <String>['lib/src/os/win.dart']);
    expect(model.seams!.runsOn.last.systems, <String>['android', 'linux']);
  });

  test('a seams without runs_on has none', () {
    expect(fixtureModel().seams!.runsOn, isEmpty);
  });

  test('a system id that is not an id is refused, naming the entry', () {
    expect(
      () => withRunsOn('  runs_on:\n    - { files: [lib/src/os/win.dart], systems: ["Win Dows"] }\n'),
      throwsA(isA<FormatException>()
          .having((FormatException e) => e.message, 'message', contains('seams.runs_on[0].systems'))),
    );
  });

  test('an entry without systems, or with another key, is refused', () {
    expect(
      () => withRunsOn('  runs_on:\n    - { files: [lib/src/os/win.dart] }\n'),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => withRunsOn('  runs_on:\n    - { files: [a.dart], systems: [windows], why: x }\n'),
      throwsA(isA<FormatException>()
          .having((FormatException e) => e.message, 'message', contains('seams.runs_on[0]'))),
    );
  });
}
