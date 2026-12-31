import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/lock.dart';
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

  group('check, against the lock', () {
    const String entry = '  runs_on:\n    - { files: [lib/src/os/apple.dart], systems: [ios] }\n';
    const List<String> before = <String>[
      'file\tlib/src/os/apple.dart',
      'native symbol fsync',
      'native-at\tfsync\tlib/src/os/apple.dart',
    ];

    /// The messages for [facts] against a lock that has `fsync` on [on].
    List<String> found(List<String> facts, {String runsOn = entry, Set<String>? on = const <String>{'ios'}}) =>
        <String>[
          for (final Problem p in lockedSystemProblems(
              withRunsOn(runsOn),
              facts,
              Lock('r', const <String, Map<String, String>>{}, const <String, RangeFacts>{},
                  calls: <LockCall>[LockCall('native symbol fsync', on: on)]),
              const <String>['android', 'ios']))
            '${p.kind}: ${p.message}',
        ];

    test('a file that no entry names is named, with the systems its calls count for', () {
      expect(found(before), isEmpty);
      expect(
          found(<String>[
            ...before,
            'file\tlib/src/os/apple_flush.dart',
            'native-at\tfsync\tlib/src/os/apple_flush.dart',
          ]),
          <String>[
            'stale-lock: lib/src/os/apple_flush.dart: no seams.runs_on entry names it, so its call fsync counts for '
                'android, ios, and the lock has it for ios; name the file if it runs on fewer systems, then run lock',
          ]);
    });
    test('a new call of such a file is named too, and its calls stand in one line', () {
      expect(
          found(<String>[
            ...before,
            'native-at\tfsync\tlib/src/os/apple_flush.dart',
            'native-at\tgetattrlist\tlib/src/os/apple_flush.dart',
          ]).single,
          startsWith('stale-lock: lib/src/os/apple_flush.dart: no seams.runs_on entry names it, so its calls fsync, getattrlist count for android, ios, '));
    });
    test('an entry that moved since the lock was written is stale', () {
      expect(found(before, on: const <String>{'android', 'ios'}), <String>[
        'stale-lock: native symbol fsync: the files that call it run on ios, and the lock has it for android, ios; run lock',
      ]);
    });
    test('a model that names no file asks nothing', () {
      expect(found(before, runsOn: '', on: null), isEmpty);
    });
  });
}
