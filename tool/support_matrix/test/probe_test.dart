@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/probe.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

final String script = File('bin/support_matrix.dart').absolute.path;
final String fixtures = Directory(fixtureDir).absolute.path;
final String dart = Platform.resolvedExecutable;

ProcessResult gate(List<String> args, String cwd) =>
    Process.runSync(dart, <String>[script, ...args], workingDirectory: cwd);

List<String> lines(Object? text) =>
    '$text'.split('\n').where((String l) => l.isNotEmpty).toList();

const String probePath = 'test/support_probe.g.dart';

/// A model with seams, two names, a probe path and one ignored exception.
Model probeModel({String probe = 'probe: test/p.g.dart'}) => parseModel('''
$probe
seams:
  web: [lib/web]
names:
  navigator: Navigator
  locks: Navigator.locks
exceptions:
  - call: LockManager.*
    how: ignored
    why: newer than the floor
${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}''');

Lock lockOf(Model model, List<LockCall> calls) => Lock(
      'ref',
      const <String, Map<String, String>>{},
      buildLock(model, const <String, Map<String, String>>{}, 'ref').ranges,
      calls: calls,
    );

final RegExp _entry = RegExp(
    r"call: '([^']*)',?\s+owner: '([^']*)',?\s+property: '([^']*)',?\s+excepted: (true|false)");

/// Every entry of a rendered probe as `call|owner|property|excepted`.
List<String> entries(String text) => <String>[
      for (final RegExpMatch m in _entry.allMatches(text))
        '${m[1]}|${m[2]}|${m[3]}|${m[4]}',
    ];

String render(List<LockCall> calls) {
  final Model model = probeModel();
  return renderProbe(model, lockOf(model, calls));
}

int stale(ProcessResult result) => lines(result.stderr)
    .where((String l) => l.startsWith('ERROR stale-probe: '))
    .length;

void main() {
  group('renderProbe', () {
    test('equals the golden file on the fixtures', () {
      expect(renderProbe(fixtureModel(), fixtureLock()),
          fixture('golden/support_probe.g.dart'));
    });

    test('the probe command prints the golden file', () {
      final ProcessResult result =
          gate(<String>['probe', '--model', 'support.yaml'], fixtures);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, fixture('golden/support_probe.g.dart'));
    });

    test('the golden file is formatted and has no analyzer finding', () {
      final Directory dir = scanCopy();
      final File file = File('${dir.path}/probe.g.dart')
        ..writeAsStringSync(renderProbe(fixtureModel(), fixtureLock()));
      final ProcessResult format = Process.runSync(
        dart,
        <String>['format', '--output=none', '--set-exit-if-changed', file.path],
        workingDirectory: dir.path,
      );
      expect(format.exitCode, 0, reason: '${format.stdout}${format.stderr}');
      final ProcessResult analyze = Process.runSync(
        dart,
        <String>['analyze', '--fatal-infos', file.path],
        workingDirectory: dir.path,
      );
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}${analyze.stderr}');
    });

    test('each kind of call gives its owner and property', () {
      expect(
        entries(render(<LockCall>[
          LockCall('web type X', key: 'api.X'),
          LockCall('web construct X', key: 'api.X.X'),
          LockCall('web member X.m', key: 'api.X.m'),
          LockCall('web member X.m_', key: 'api.X.m'),
          LockCall('web setter X.m', key: 'api.X.m'),
          LockCall('web static X.m', key: 'api.X.m_static'),
          LockCall('web name navigator', key: 'api.Navigator'),
          LockCall('web name locks', key: 'api.Navigator.locks'),
        ])),
        <String>[
          'web type X||X|false',
          'web construct X||X|false',
          'web member X.m|X.prototype|m|false',
          'web member X.m_|X.prototype|m|false',
          'web setter X.m|X.prototype|m|false',
          'web static X.m|X|m|false',
          'web name navigator||Navigator|false',
          'web name locks|Navigator.prototype|locks|false',
        ],
      );
    });

    test('a call without a key, an argument line and a native call have no entry', () {
      expect(
        entries(render(<LockCall>[
          LockCall('web type Z'),
          LockCall('web argument X.options Y', key: 'api.Y'),
          LockCall('native call open', key: 'api.open'),
        ])),
        isEmpty,
      );
    });

    test('two calls with the same owner and property are both kept', () {
      expect(
        entries(render(<LockCall>[
          LockCall('web member X.m', key: 'api.X.m'),
          LockCall('web setter X.m', key: 'api.X.m'),
        ])),
        hasLength(2),
      );
    });

    test('a call an exception covers is excepted', () {
      expect(
        entries(render(<LockCall>[
          LockCall('web member LockManager.request', key: 'api.LockManager.request'),
          LockCall('web member X.m', key: 'api.X.m'),
        ])),
        <String>[
          'web member LockManager.request|LockManager.prototype|request|true',
          'web member X.m|X.prototype|m|false',
        ],
      );
    });

    test('a quote, a backslash or a dollar in a call line is a StateError', () {
      for (final String line in <String>[
        "web type A'B",
        r'web type A\B',
        r'web type A$B',
      ]) {
        expect(() => render(<LockCall>[LockCall(line, key: 'api.A')]),
            throwsStateError,
            reason: line);
      }
    });

    test('a name the model does not map is a StateError', () {
      expect(
          () => render(<LockCall>[LockCall('web name nowhere', key: 'api.N')]),
          throwsStateError);
    });
  });

  group('the model key', () {
    test('probe without seams is a FormatException at probe', () {
      expect(
        () => parseModel('probe: p.dart\n${smallModel()}'),
        throwsA(isA<FormatException>()
            .having((FormatException e) => e.message, 'message', startsWith('probe'))),
      );
    });

    test('the fixture names its probe', () {
      expect(fixtureModel().probe, probePath);
    });
  });

  group('check, write', () {
    test('check reports a missing probe, then none after write, then one changed character', () {
      final Directory dir = scanCopy();
      final List<String> args = <String>['check', '--model', 'support.yaml'];
      final ProcessResult missing = gate(args, dir.path);
      expect(stale(missing), 1);
      expect(missing.stderr,
          contains('ERROR stale-probe: $probePath: the file does not exist'));

      expect(gate(<String>['write', '--model', 'support.yaml'], dir.path).exitCode, 0);
      expect(stale(gate(args, dir.path)), 0);

      final File file = File('${dir.path}/$probePath');
      file.writeAsStringSync(file.readAsStringSync().replaceFirst('missing', 'missinG'));
      final ProcessResult changed = gate(args, dir.path);
      expect(stale(changed), 1);
      expect(changed.stderr,
          contains('ERROR stale-probe: $probePath: differs from what the model yields'));
    });

    test('write creates the file and a second write changes nothing', () {
      final Directory dir = scanCopy();
      final List<String> args = <String>['write', '--model', 'support.yaml'];
      expect(File('${dir.path}/$probePath').existsSync(), isFalse);
      final ProcessResult first = gate(args, dir.path);
      expect(first.exitCode, 0, reason: '${first.stderr}');
      expect(lines(first.stdout), contains(probePath));
      expect(File('${dir.path}/$probePath').readAsStringSync(),
          fixture('golden/support_probe.g.dart'));
      final ProcessResult second = gate(args, dir.path);
      expect(second.exitCode, 0, reason: '${second.stderr}');
      expect(lines(second.stdout), isEmpty);
    });
  });
}
