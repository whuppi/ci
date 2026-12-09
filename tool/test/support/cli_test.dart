import 'dart:io';

import 'package:test/test.dart';

import 'helpers.dart';

final String script = File('support/support_gate.dart').absolute.path;
final String fixtures = Directory(fixtureDir).absolute.path;

ProcessResult gate(List<String> args, {String? cwd}) {
  return Process.runSync(
    Platform.resolvedExecutable,
    <String>[script, ...args],
    workingDirectory: cwd ?? fixtures,
  );
}

List<String> fixtureArgs(String command) => <String>[
      command,
      '--model',
      'support.yaml',
      '--workflow',
      'full-test.yml',
    ];

List<String> lines(Object? text) =>
    '$text'.split('\n').where((String l) => l.isNotEmpty).toList();

void main() {
  group('check', () {
    test('on the fixtures: the summaries, 20 errors and the rest counted', () {
      final ProcessResult result = gate(fixtureArgs('check'));
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(lines(result.stdout), <String>[
        'support: web: 480 combinations, 384 exist: run 7, argued 64, todo 313',
        'support: native: 90 combinations, 56 exist: run 3, no verdict 53',
        'support: FAIL (53 problems)',
      ]);
      final List<String> errors = lines(result.stderr);
      expect(errors, hasLength(21));
      expect(errors.last, 'ERROR no-verdict: and 33 more');
      for (final String error in errors.take(20)) {
        expect(error, startsWith('ERROR no-verdict: native/'));
      }
    });

    test('on a clean model it prints ok and exits 0', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_gate_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/m.yaml').writeAsStringSync(smallModel(extra: '''
    verdicts:
      - { at: { a: [a1, a2] }, proof: argued, why: fine }'''));
      File('${dir.path}/w.yml').writeAsStringSync(smallWorkflow(<String>[]));
      final ProcessResult result = gate(
        <String>['check', '--model', 'm.yaml', '--workflow', 'w.yml'],
        cwd: dir.path,
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(lines(result.stdout), <String>[
        'support: w: 8 combinations, 8 exist: argued 8',
        'support: ok',
      ]);
      expect(result.stderr, isEmpty);
    });

    test('a bad model exits 2 with its path on stderr', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_gate_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/m.yaml').writeAsStringSync('machines: {}\nworlds: {}\nzzz: 1\n');
      final ProcessResult result = gate(
        <String>['check', '--model', 'm.yaml', '--workflow', 'w.yml'],
        cwd: dir.path,
      );
      expect(result.exitCode, 2);
      expect(result.stderr, contains('zzz'));
    });

    test('a missing model file exits 2', () {
      final ProcessResult result =
          gate(<String>['check', '--model', 'nope.yaml', '--workflow', 'full-test.yml']);
      expect(result.exitCode, 2);
    });
  });

  group('usage', () {
    test('no command, an unknown command and a missing argument exit 2', () {
      expect(gate(<String>[]).exitCode, 2);
      expect(gate(<String>['frobnicate']).exitCode, 2);
      expect(gate(<String>['suggest', '--model', 'support.yaml']).exitCode, 2);
      expect(gate(<String>['check', '--bogus']).exitCode, 2);
      expect(gate(<String>['check', '--model']).exitCode, 2);
    });

    test('suggest of an unknown world exits 2', () {
      expect(gate(<String>[...fixtureArgs('suggest'), 'nowhere']).exitCode, 2);
    });
  });

  group('suggest', () {
    test('prints existing cells of the world, one per line', () {
      final ProcessResult result =
          gate(<String>[...fixtureArgs('suggest'), 'native']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final List<String> ids = lines(result.stdout);
      expect(ids, isNotEmpty);
      for (final String id in ids) {
        expect(id, startsWith('native/'));
      }
      expect(ids.toSet(), hasLength(ids.length));
      expect(gate(<String>[...fixtureArgs('suggest'), 'native']).stdout,
          result.stdout);
    });
  });

  group('cell', () {
    test('prints the make line and the machine of a web cell', () {
      final ProcessResult result = gate(<String>[
        ...fixtureArgs('cell'),
        'web/firefox/linux/newest/private/js/window',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(lines(result.stdout), <String>[
        'make test-web BROWSER=firefox VARIANT=private',
        'machine: where=linux',
      ]);
    });

    test('prints the row line of a native cell', () {
      final ProcessResult result = gate(
          <String>[...fixtureArgs('cell'), 'native/linux/x64/fat/pinned']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(lines(result.stdout), <String>[
        'make test-unit',
        'machine: system=linux, cpu=x64',
        'row: fat-volume=fat',
      ]);
    });

    test('a cell that cannot exist exits 1 with the why', () {
      final ProcessResult result = gate(<String>[
        ...fixtureArgs('cell'),
        'web/safari/linux/newest/normal/js/window',
      ]);
      expect(result.exitCode, 1);
      expect(result.stderr, contains("does not exist: Safari exists on Apple's systems only"));
    });

    test('an id that is no cell exits 1', () {
      final ProcessResult result =
          gate(<String>[...fixtureArgs('cell'), 'web/nonsense']);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('no such cell'));
    });
  });
}
