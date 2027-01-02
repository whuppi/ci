@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'helpers.dart';

final String script = File('bin/support_matrix.dart').absolute.path;
final String fixtures = Directory(fixtureDir).absolute.path;

ProcessResult gate(List<String> args, {String? cwd}) {
  return Process.runSync(
    Platform.resolvedExecutable,
    <String>[script, ...args],
    workingDirectory: cwd ?? fixtures,
  );
}

List<String> fixtureArgs(String command) =>
    <String>[command, '--model', 'support.yaml'];

List<String> lines(Object? text) =>
    '$text'.split('\n').where((String l) => l.isNotEmpty).toList();

/// How many problems of [kind] the error lines name, counting "and N more".
int problemCount(List<String> errors, String kind) {
  int count = 0;
  for (final String error in errors) {
    final RegExpMatch? more = RegExp('^ERROR $kind: and (\\d+) more\$').firstMatch(error);
    if (more != null) {
      count += int.parse(more.group(1)!);
    } else if (error.startsWith('ERROR $kind: ')) {
      count++;
    }
  }
  return count;
}

/// Makes [dir] a git repository with every file of it added, so `check` sees
/// them as tracked.
void gitAddAll(Directory dir) {
  for (final List<String> args in <List<String>>[
    <String>['init', '-q'],
    <String>['add', '-A'],
  ]) {
    final ProcessResult result =
        Process.runSync('git', args, workingDirectory: dir.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }
}

/// A temporary copy of the fixtures, deleted when the test ends.
Directory fixtureCopy() {
  final Directory dir = Directory.systemTemp.createTempSync('support_matrix_');
  addTearDown(() => dir.deleteSync(recursive: true));
  for (final String name in <String>[
    'support.yaml',
    'full-test.yml',
    'ci.yml',
    'Makefile',
    'README.md',
    'support.lock.json',
    'row-steps.yml',
    'supported-platforms.md',
    'native_symbols.yaml',
    'docs/CAPABILITY_ROADMAP.md',
  ]) {
    final File target = File('${dir.path}/$name');
    target.parent.createSync(recursive: true);
    target.writeAsStringSync(fixture(name));
  }
  for (final String name in <String>['lib', 'stubs', 'system']) {
    copyTree(Directory('$fixtureDir/$name'), Directory('${dir.path}/$name'));
  }
  File('$fixtureDir/bcd.json').copySync('${dir.path}/bcd.json');
  writePackageConfig(dir);
  writePlanTable(dir, 'support.yaml');
  return dir;
}

List<String> staleFiles(ProcessResult result) => <String>[
      for (final String error in lines(result.stderr))
        if (error.startsWith('ERROR stale-block: '))
          error.substring('ERROR stale-block: '.length).split(':').first,
    ];

void main() {
  group('check', () {
    test('on the fixtures: the summaries, the counts, four stale blocks, a stale doc and a stale probe', () {
      final ProcessResult result = gate(fixtureArgs('check'), cwd: fixtureCopy().path);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(lines(result.stdout).take(3).join('\n'), golden('summary').trimRight());
      expect(lines(result.stdout).last, 'support: FAIL (120 problems)');
      final List<String> errors = lines(result.stderr);
      expect(problemCount(errors, 'no-verdict'), 104);
      expect(problemCount(errors, 'group-not-run'), 10);
      expect(problemCount(errors, 'call-above-floor'), 0);
      expect(problemCount(errors, 'stale-block'), 3);
      expect(problemCount(errors, 'stale-doc'), 1);
      expect(problemCount(errors, 'stale-probe'), 1);
      expect(problemCount(errors, 'missing-lock'), 0);
      expect(problemCount(errors, 'stale-lock'), 0);
      expect(errors, contains('ERROR no-verdict: and 84 more'));
      expect(staleFiles(result), <String>['ci.yml', 'Makefile', 'README.md']);
    });

    test('write creates tool/unread.txt from the unread list, and check finds it stale without a git repository', () {
      final Directory dir = fixtureCopy();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync("${model.readAsStringSync()}unread: ['*.md']\n");
      final ProcessResult written = gate(fixtureArgs('write'), cwd: dir.path);
      expect(written.exitCode, 0, reason: '${written.stderr}');
      expect(File('${dir.path}/tool/unread.txt').readAsStringSync(),
          '# Written by make support-write from tool/support.yaml; do not edit.\n*.md\n');
      final ProcessResult checked = gate(fixtureArgs('check'), cwd: dir.path);
      expect(checked.exitCode, 1);
      expect(checked.stderr, contains('ERROR unread-matches-nothing: "*.md": git could not list the tracked files'));
      expect(checked.stderr, isNot(contains('stale-unread')));
    });

    test('a tool/unread.txt with no unread list in the model is stale', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/tool/unread.txt')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('*.md\n');
      final ProcessResult result = gate(fixtureArgs('check'), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(result.stderr, contains(
          'ERROR stale-unread: tool/unread.txt: the model has no unread list; delete the file'));
    });

    test('a pattern that matches a workflow is unread-matches-workflow', () {
      final Directory dir = fixtureCopy();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync("${model.readAsStringSync()}unread: ['.github/workflows/*.yml']\n");
      File('${dir.path}/.github/workflows/x.yml')
        ..createSync(recursive: true)
        ..writeAsStringSync('on: push\n');
      gitAddAll(dir);
      final ProcessResult result = gate(fixtureArgs('check'), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('ERROR unread-matches-workflow: '
          '".github/workflows/*.yml" matches .github/workflows/x.yml, which a row reads'));
    });

    test('a pattern that matches an action definition is unread-matches-workflow', () {
      final Directory dir = fixtureCopy();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync('${model.readAsStringSync()}unread: [\'actions/*\']\n');
      File('${dir.path}/actions/demo/action.yml')
        ..createSync(recursive: true)
        ..writeAsStringSync('runs:\n  using: composite\n');
      gitAddAll(dir);
      final ProcessResult result = gate(fixtureArgs('check'), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(result.stderr, contains(
          'ERROR unread-matches-workflow: "actions/*" matches actions/demo/action.yml, which a row reads'));
    });

    test('a missing rows block is bad-rows-block', () {
      final Directory dir = fixtureCopy();
      final File wf = File('${dir.path}/full-test.yml');
      wf.writeAsStringSync(wf.readAsStringSync().replaceAll('# support:begin rows\n', ''));
      final ProcessResult result =
          gate(<String>['check', '--model', 'support.yaml'], cwd: dir.path);
      expect(result.exitCode, 1);
      expect(result.stderr, contains(
          'ERROR bad-rows-block: the model has rows and no generated file carries '
          'the rows block; add its marker lines to the workflow'));
    });

    test('a row_steps file that reads the matrix is row-steps', () {
      final Directory dir = fixtureCopy();
      final File steps = File('${dir.path}/row-steps.yml');
      String said(String text) {
        steps.writeAsStringSync(text);
        return '${gate(<String>['check', '--model', 'support.yaml'], cwd: dir.path).stderr}';
      }

      for (final String read in <String>[
        r'- run: echo "${{ toJSON(matrix) }}"',
        r'- run: echo "${{ matrix.make }}"',
        r'''- run: echo "${{ format('{0}', matrix['make']) }}"''',
        "- if: matrix.make == 'test-fuel'\n  run: x",
        "- if: >-\n    always() &&\n    matrix.make == 'test-fuel'\n  run: x",
      ]) {
        expect(said('$read\n'), contains('ERROR row-steps: row-steps.yml: the steps read the row from env.CI_ROW'), reason: read);
      }
      for (final String fine in <String>[
        r'- run: echo "${{ fromJSON(env.CI_ROW).make }}"',
        '# - run: \${{ matrix.make }}\n- run: tool/support_matrix.sh && echo the matrix.',
      ]) {
        expect(said('$fine\n'), isNot(contains('ERROR row-steps')), reason: fine);
      }
    });

    test('write writes nothing over a steps file that reads the matrix', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/row-steps.yml').writeAsStringSync('- run: echo "\${{ matrix.make }}"\n');
      final String before = File('${dir.path}/full-test.yml').readAsStringSync();
      final ProcessResult result = gate(<String>['write', '--model', 'support.yaml'], cwd: dir.path);
      expect(result.exitCode, isNot(0));
      expect('${result.stderr}', contains('ERROR row-steps'));
      expect(File('${dir.path}/full-test.yml').readAsStringSync(), before);
    });

    test('a drawn row whose steps file has no step of id row running actions/row is row-steps, at check and at write', () {
      final Directory dir = fixtureCopy();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(model.readAsStringSync().replaceFirst(
          'subject: product, timeout_minutes: 20 }', 'subject: product, timeout_minutes: 20, hardware: { maker: intel } }'));
      const String said = 'ERROR row-steps: row-steps.yml: a row is drawn, and no step of id row runs actions/row; write `id: row`';
      for (final String command in <String>['check', 'write']) {
        final ProcessResult result = gate(<String>[command, '--model', 'support.yaml'], cwd: dir.path);
        expect(result.exitCode, isNot(0), reason: command);
        expect('${result.stderr}', contains(said), reason: command);
      }
      final File steps = File('${dir.path}/row-steps.yml');
      steps.writeAsStringSync(steps.readAsStringSync().replaceFirst('- name: Read the row\n', '- name: Read the row\n  id: row\n'));
      expect('${gate(<String>['check', '--model', 'support.yaml'], cwd: dir.path).stderr}', isNot(contains('ERROR row-steps')));
    });

    test('a gate with no gate-needs block is bad-gate-block', () {
      final Directory dir = fixtureCopy();
      final File wf = File('${dir.path}/full-test.yml');
      wf.writeAsStringSync(wf.readAsStringSync().replaceAll('    # support:begin gate-needs\n', ''));
      final ProcessResult result =
          gate(<String>['check', '--model', 'support.yaml'], cwd: dir.path);
      expect(result.exitCode, 1);
      expect(result.stderr, contains(
          'ERROR bad-gate-block: no generated file carries the gate-needs block; '
          'add its marker lines to the gate job'));
    });



    test('on a clean model it prints ok and exits 0', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_matrix_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/m.yaml').writeAsStringSync(smallModel(
        extra: '''
    verdicts:
      - { at: { a: [a1, a2] }, verdict: upstream, why: fine }''',
        rows: <String>[smallRow('a1', 'b1', 'c1')],
      ));
      writePlanTable(dir, 'm.yaml');
      final ProcessResult result =
          gate(<String>['check', '--model', 'm.yaml'], cwd: dir.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(lines(result.stdout), <String>[
        'support: w: 8 combinations, 8 exist: tested 1, upstream 7',
        'support: ok',
      ]);
      expect(result.stderr, isEmpty);
    });

    test('a bad model exits 2 with its path on stderr', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_matrix_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/m.yaml')
          .writeAsStringSync('runners: {}\nchecks: {}\nworlds: {}\nzzz: 1\n');
      final ProcessResult result =
          gate(<String>['check', '--model', 'm.yaml'], cwd: dir.path);
      expect(result.exitCode, 2);
      expect(result.stderr, contains('zzz'));
    });

    test('a missing model file exits 2', () {
      expect(gate(<String>['check', '--model', 'nope.yaml']).exitCode, 2);
    });

    test('a generated file that does not exist is a missing-block', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_matrix_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/m.yaml').writeAsStringSync(
          'generated: [none.yml]\n${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}');
      final ProcessResult result =
          gate(<String>['check', '--model', 'm.yaml'], cwd: dir.path);
      expect(problemCount(lines(result.stderr), 'missing-block'), 1);
    });
  });

  group('write', () {
    test('writes each block at its marker, then check has no stale block', () {
      final Directory dir = fixtureCopy();
      final ProcessResult written =
          gate(fixtureArgs('write'), cwd: dir.path);
      expect(written.exitCode, 0, reason: '${written.stderr}');
      expect(lines(written.stdout), <String>[
        'ci.yml',
        'Makefile',
        'README.md',
        'docs/SUPPORT.md',
        'test/support_probe.g.dart',
      ]);

      final ProcessResult checked = gate(fixtureArgs('check'), cwd: dir.path);
      expect(staleFiles(checked), isEmpty);
      expect(problemCount(lines(checked.stderr), 'stale-doc'), 0);
      expect(problemCount(lines(checked.stderr), 'no-verdict'), 104);

      final List<String> workflow =
          File('${dir.path}/full-test.yml').readAsLinesSync();
      final int begin = workflow.indexOf('# support:begin rows');
      expect(workflow[begin + 1], '  rows-ahead:');
      expect(workflow,
          contains('          - { name: "pkg: Web (ubuntu-x64)", '
              'runner: "\${{ fromJSON(needs.plan.outputs.runners)[\'ubuntu-24.04\'] }}", '
              'make: test-web, chrome: true, timeout_minutes: 30, job_timeout_minutes: 34, class: base }'));
      expect(File('${dir.path}/Makefile').readAsStringSync(),
          contains('# support:begin make-check\n${golden('make-check')}# support:end'));
      expect(File('${dir.path}/README.md').readAsStringSync(), '''
# A package

Text a person wrote.

## Platform support

<!-- support:begin readme -->
${golden('readme')}<!-- support:end readme -->

More text a person wrote.
''');
    });

    test('a second write changes nothing and prints nothing', () {
      final Directory dir = fixtureCopy();
      gate(fixtureArgs('write'), cwd: dir.path);
      final Map<String, String> before = <String, String>{
        for (final String name in <String>['full-test.yml', 'ci.yml', 'Makefile'])
          name: File('${dir.path}/$name').readAsStringSync(),
      };
      final ProcessResult again = gate(fixtureArgs('write'), cwd: dir.path);
      expect(again.exitCode, 0);
      expect(lines(again.stdout), isEmpty);
      for (final MapEntry<String, String> entry in before.entries) {
        expect(File('${dir.path}/${entry.key}').readAsStringSync(), entry.value);
      }
    });

    test('a hand-edited generated line is stale in that file only', () {
      final Directory dir = fixtureCopy();
      gate(fixtureArgs('write'), cwd: dir.path);
      final File ci = File('${dir.path}/ci.yml');
      ci.writeAsStringSync(ci.readAsStringSync().replaceFirst('timeout_minutes: 15', 'timeout_minutes: 16'));
      final ProcessResult checked = gate(fixtureArgs('check'), cwd: dir.path);
      expect(staleFiles(checked), <String>['ci.yml']);
      expect(checked.stderr, contains('ci.yml: fast'));
    });

    test('a model with a problem writes nothing', () {
      final Directory dir = fixtureCopy();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(model
          .readAsStringSync()
          .replaceFirst('runner: ubuntu-24.04,        timeout_minutes: 30 }', 'runner: ghost, timeout_minutes: 30 }'));
      final ProcessResult written = gate(fixtureArgs('write'), cwd: dir.path);
      expect(written.exitCode, 1);
      expect(written.stderr, contains('ERROR unknown-runner'));
      expect(File('${dir.path}/Makefile').readAsStringSync(), fixture('Makefile'));
    });
  });

  group('rows and block', () {
    test('rows prints the golden rows', () {
      final ProcessResult result = gate(fixtureArgs('rows'));
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, golden('rows'));
    });

    test('row_keys: the file is read from the tool tree, so a package needs no copy', () {
      final Directory dir = fixtureCopy();
      final File model = File('${dir.path}/support.yaml');
      final String base = model.readAsStringSync();
      model.writeAsStringSync('row_keys: tool/row_keys.txt\n$base');
      final ProcessResult fromTree = gate(fixtureArgs('check'), cwd: dir.path);
      expect(fromTree.stderr, isNot(contains('row_keys')));
      expect(fromTree.exitCode, isNot(2));
      model.writeAsStringSync('row_keys: tool/missing-keys.txt\n$base');
      final ProcessResult missing = gate(fixtureArgs('check'), cwd: dir.path);
      expect(missing.exitCode, 2);
      expect(missing.stderr, contains('support: row_keys: '));
      expect(missing.stderr, contains('tool/missing-keys.txt does not exist'));
    });

    test('a row without a timeout_minutes prints and writes its check\'s', () {
      final Directory dir = fixtureCopy();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(model
          .readAsStringSync()
          .replaceFirst('subject: product, timeout_minutes: 30 }', 'subject: product, timeout_minutes: 45 }')
          .replaceFirst('runner: ubuntu-24.04,        timeout_minutes: 30 }', 'runner: ubuntu-24.04 }'));
      final ProcessResult rows = gate(fixtureArgs('rows'), cwd: dir.path);
      expect(rows.exitCode, 0, reason: '${rows.stderr}');
      expect(lines(rows.stdout).first,
          'pkg: Web (ubuntu-x64) | base | ubuntu-24.04 | test-web | - | chrome: true | 45 | web/test-web/chrome/linux/newest/normal/js');
      final ProcessResult block =
          gate(<String>[...fixtureArgs('block'), 'rows'], cwd: dir.path);
      expect(block.exitCode, 0, reason: '${block.stderr}');
      expect(block.stdout, contains('timeout_minutes: 45, job_timeout_minutes: 49, class: base }'));
    });

    for (final String name in <String>[
      'rows',
      'fast',
      'make-check',
      'readme',
    ]) {
      test('block $name prints the golden file', () {
        final ProcessResult result = gate(<String>[...fixtureArgs('block'), name]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(result.stdout, golden(name == 'rows' ? 'rows-block' : name));
      });
    }

    test('block of an unknown name exits 2', () {
      expect(gate(<String>[...fixtureArgs('block'), 'nope']).exitCode, 2);
    });

    test('block matrix prints nothing: the block is split by class', () {
      expect(gate(<String>[...fixtureArgs('block'), 'matrix']).exitCode, 2);
    });
  });

  group('usage', () {
    test('no command, an unknown command and a missing argument exit 2', () {
      expect(gate(<String>[]).exitCode, 2);
      expect(gate(<String>['frobnicate']).exitCode, 2);
      expect(gate(<String>['suggest', '--model', 'support.yaml']).exitCode, 2);
      expect(gate(<String>['block', '--model', 'support.yaml']).exitCode, 2);
      expect(gate(<String>['check', '--bogus']).exitCode, 2);
      expect(gate(<String>['check', '--model']).exitCode, 2);
      expect(gate(<String>['check', '--workflow', 'x']).exitCode, 2);
    });

    test('suggest of an unknown world exits 2', () {
      expect(gate(<String>[...fixtureArgs('suggest'), 'nowhere']).exitCode, 2);
    });
  });

  group('doc', () {
    test('prints the golden document and exits 0 whatever the problems are', () {
      final ProcessResult result = gate(fixtureArgs('doc'));
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, fixture('golden/SUPPORT.md'));
    });

    test('a missing lock stops it with exit 2 and prints nothing', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/support.lock.json').deleteSync();
      final ProcessResult result = gate(fixtureArgs('doc'), cwd: dir.path);
      expect(result.exitCode, 2);
      expect(result.stdout, isEmpty);
    });

    test('write creates the folder and the golden document', () {
      final Directory dir = fixtureCopy();
      expect(File('${dir.path}/docs/SUPPORT.md').existsSync(), isFalse);
      final ProcessResult result = gate(fixtureArgs('write'), cwd: dir.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(File('${dir.path}/docs/SUPPORT.md').readAsStringSync(),
          fixture('golden/SUPPORT.md'));
    });

    test('a second write changes nothing, and one edited character is a stale-doc', () {
      final Directory dir = fixtureCopy();
      gate(fixtureArgs('write'), cwd: dir.path);
      final File doc = File('${dir.path}/docs/SUPPORT.md');
      final String before = doc.readAsStringSync();
      final ProcessResult again = gate(fixtureArgs('write'), cwd: dir.path);
      expect(again.exitCode, 0);
      expect(lines(again.stdout), isEmpty);
      expect(doc.readAsStringSync(), before);
      expect(problemCount(lines(gate(fixtureArgs('check'), cwd: dir.path).stderr),
          'stale-doc'), 0);

      doc.writeAsStringSync(before.replaceFirst('## Problems', '## Problem'));
      final ProcessResult checked = gate(fixtureArgs('check'), cwd: dir.path);
      expect(problemCount(lines(checked.stderr), 'stale-doc'), 1);
      expect(checked.stderr, contains('docs/SUPPORT.md'));
    });

    test('a missing document is a stale-doc', () {
      final Directory dir = fixtureCopy();
      final ProcessResult checked = gate(fixtureArgs('check'), cwd: dir.path);
      expect(problemCount(lines(checked.stderr), 'stale-doc'), 1);
    });

    test('the page command is gone', () {
      expect(gate(<String>['page', '--model', 'support.yaml', '--out', 'p.html']).exitCode, 2);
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

  group('lock', () {
    const String ref = '080d98a0314d1ea7de80d9d9f577a4b6feb08f2e';
    List<String> lockArgs() => <String>[
          'lock',
          '--model',
          'support.yaml',
          '--flutter',
          'supported-platforms.md',
          '--flutter-ref',
          ref,
          '--bcd',
          'bcd.json',
          '--system',
          'system',
          '--native',
          'native_symbols.yaml',
        ];

    test('writes the golden lock, byte for byte', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/support.lock.json').deleteSync();
      final ProcessResult result = gate(lockArgs(), cwd: dir.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(File('${dir.path}/support.lock.json').readAsStringSync(),
          fixture('golden/support.lock.json'));
    });

    test('the native table defaults to the one beside the model, so a package needs no flag', () {
      final Directory dir = fixtureCopy();
      final List<String> all = lockArgs();
      final List<String> defaulted = all.sublist(0, all.length - 2);
      final ProcessResult byDefault = gate(defaulted, cwd: dir.path);
      expect(byDefault.exitCode, 0, reason: '${byDefault.stderr}');
      expect(File('${dir.path}/support.lock.json').readAsStringSync(),
          fixture('golden/support.lock.json'));
    });

    test('a native call with no table beside the model names the file to create', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/native_symbols.yaml').deleteSync();
      final List<String> all = lockArgs();
      final ProcessResult result = gate(all.sublist(0, all.length - 2), cwd: dir.path);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect('${result.stderr}', contains('ERROR unknown-symbol'));
      expect('${result.stderr}', contains('native_symbols.yaml'));
    });

    test('creates the folder of the lock file when it is not there', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/support.lock.json').deleteSync();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(model
          .readAsStringSync()
          .replaceFirst('lock: support.lock.json', 'lock: made/here/support.lock.json'));
      final ProcessResult result = gate(lockArgs(), cwd: dir.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(lines(result.stdout), <String>['made/here/support.lock.json']);
      expect(File('${dir.path}/made/here/support.lock.json').readAsStringSync(),
          fixture('golden/support.lock.json'));
    });

    test('an unknown card stops it with exit 1 and writes nothing', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/support.lock.json').deleteSync();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(
          model.readAsStringSync().replaceFirst('flutter: Safari', 'flutter: Opera'));
      final ProcessResult result = gate(lockArgs(), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('ERROR unknown-card'));
      expect(File('${dir.path}/support.lock.json').existsSync(), isFalse);
    });

    test('a phrase with no number stops it with exit 1', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/support.lock.json').deleteSync();
      final File cards = File('${dir.path}/supported-platforms.md');
      cards.writeAsStringSync(
          cards.readAsStringSync().replaceFirst('supported="15.6 and newer"', 'supported="recent"'));
      final ProcessResult result = gate(lockArgs(), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('ERROR bad-phrase'));
      expect(File('${dir.path}/support.lock.json').existsSync(), isFalse);
    });

    test('without --flutter-ref it is a usage error', () {
      expect(gate(<String>['lock', '--model', 'support.yaml', '--flutter', 'x']).exitCode, 2);
    });

    test('a model with a flutter: range needs the two flags', () {
      final ProcessResult result = gate(<String>['lock', '--model', 'support.yaml']);
      expect(result.exitCode, 2);
      expect(result.stderr, contains('a range has flutter:'));
    });

    test('a model with no flutter: range locks with neither flag', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_lock_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/support.yaml').writeAsStringSync(
          'lock: support.lock.json\n'
          'ranges:\n'
          '  chrome: { stated: "124 and newer", arch: x64, source: "https://example.org" }\n'
          '${smallModel()}');
      final ProcessResult result =
          gate(<String>['lock', '--model', 'support.yaml'], cwd: dir.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(File('${dir.path}/support.lock.json').readAsStringSync(),
          contains('"ref": ""'));
    });

    test('check without the lock file is a missing-lock, and derives nothing', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/support.lock.json').deleteSync();
      final ProcessResult result = gate(fixtureArgs('check'), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(lines(result.stderr), hasLength(1));
      expect(problemCount(lines(result.stderr), 'missing-lock'), 1);
      expect(result.stdout, isNot(contains('combinations')));
    });

    test('check with a range the lock lacks is a stale-lock', () {
      final Directory dir = fixtureCopy();
      final File model = File('${dir.path}/support.yaml');
      model.writeAsStringSync(model
          .readAsStringSync()
          .replaceFirst('  safari:', '  edge: { flutter: Edge }\n  safari:'));
      final ProcessResult result = gate(fixtureArgs('check'), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(problemCount(lines(result.stderr), 'stale-lock'), 1);
      expect(problemCount(lines(result.stderr), 'stale-block'), 0);
    });

    test('check with a number edited by hand in the lock is a stale-lock', () {
      final Directory dir = fixtureCopy();
      final File lock = File('${dir.path}/support.lock.json');
      lock.writeAsStringSync(
          lock.readAsStringSync().replaceFirst('"newest": "37"', '"newest": "38"'));
      final ProcessResult result = gate(fixtureArgs('check'), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(problemCount(lines(result.stderr), 'stale-lock'), 1);
    });

    test('check with a lock that is not JSON is a bad-lock, not a stale-lock', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/support.lock.json').writeAsStringSync('{ not json');
      final ProcessResult result = gate(fixtureArgs('check'), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(problemCount(lines(result.stderr), 'bad-lock'), 1);
      expect(problemCount(lines(result.stderr), 'stale-lock'), 0);
    });

    test('check with a lock that is no lock is a bad-lock', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/support.lock.json').writeAsStringSync('{"ranges": {}}');
      final ProcessResult result = gate(fixtureArgs('check'), cwd: dir.path);
      expect(problemCount(lines(result.stderr), 'bad-lock'), 1);
      expect(problemCount(lines(result.stderr), 'stale-lock'), 0);
    });

    test('check with a lock file that cannot be read is a bad-lock', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/support.lock.json')
          .writeAsBytesSync(<int>[0xff, 0xfe, 0x80]);
      final ProcessResult result = gate(fixtureArgs('check'), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(problemCount(lines(result.stderr), 'bad-lock'), 1);
      expect(problemCount(lines(result.stderr), 'stale-lock'), 0);
    });

    test('write refuses a stale lock and writes nothing', () {
      final Directory dir = fixtureCopy();
      File('${dir.path}/support.lock.json').deleteSync();
      final ProcessResult result = gate(fixtureArgs('write'), cwd: dir.path);
      expect(result.exitCode, 1);
      expect(File('${dir.path}/Makefile').readAsStringSync(), fixture('Makefile'));
    });
  });

  group('cell', () {
    test('prints the make line, the runner and the keys of a web cell', () {
      final ProcessResult result = gate(<String>[
        ...fixtureArgs('cell'),
        'web/test-web/firefox/linux/newest/private/js',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(lines(result.stdout), <String>[
        'make test-web BROWSER=firefox VARIANT=private',
        'runner: where=linux',
        'keys: firefox: true',
      ]);
    });

    test('prints the keys of a native cell', () {
      final ProcessResult result = gate(
          <String>[...fixtureArgs('cell'), 'native/test-unit/linux/x64/fat/pinned']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(lines(result.stdout), <String>[
        'make test-unit',
        'runner: system=linux, cpu=x64',
        'keys: fat-volume: fat',
      ]);
    });

    test('a cell without keys has two lines', () {
      final ProcessResult result = gate(
          <String>[...fixtureArgs('cell'), 'native/test-unit/linux/x64/default/floor']);
      expect(lines(result.stdout), <String>[
        'make test-unit DART_SDK=floor',
        'runner: system=linux, cpu=x64',
      ]);
    });

    test('a cell that cannot exist exits 1 with the why', () {
      final ProcessResult result = gate(<String>[
        ...fixtureArgs('cell'),
        'web/test-web/safari/linux/newest/normal/js',
      ]);
      expect(result.exitCode, 1);
      expect(result.stderr, contains("does not exist: Safari exists on Apple's systems only"));
    });

    test('a cell with a range prints its resolved keys and range line', () {
      final ProcessResult result = gate(
          <String>[...fixtureArgs('cell'), 'app/test-example-android/linux/floor']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(lines(result.stdout), <String>[
        'make test-example-android',
        'runner: host=linux',
        'keys: android-emulator: true, api-level: 24',
        'range: api=floor is 24 of "24 to 37"',
      ]);
    });

    test('a computed range with a model floor gives the floor to templates and to the range line', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_matrix_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/support.yaml').writeAsStringSync('''
lock: support.lock.json
ranges:
  l: { tracks: bcd/chrome, floor: "80", why: "the oldest build we run" }
${smallModel(factors: '''
      a:
        range: l
        values:
          floor: { keys: { ver: "{floor}" } }
          newest: {}''')}''');
      File('${dir.path}/cards.md').writeAsStringSync('');
      final ProcessResult locked = gate(<String>[
        'lock',
        '--model',
        'support.yaml',
        '--flutter',
        'cards.md',
        '--flutter-ref',
        'abc',
      ], cwd: dir.path);
      expect(locked.exitCode, 0, reason: '${locked.stderr}');
      final ProcessResult result =
          gate(<String>[...fixtureArgs('cell'), 'w/t/floor'], cwd: dir.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(lines(result.stdout), <String>[
        'make t',
        'keys: ver: 80',
        'range: a=floor is 80 of "80 and newer"',
      ]);
    });

    test('a template for a number the range lacks is a no-number with the one message', () {
      final Directory dir = Directory.systemTemp.createTempSync('support_matrix_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/support.yaml').writeAsStringSync('''
lock: support.lock.json
ranges:
  l: { tracks: bcd/chrome }
${smallModel(factors: '''
      a:
        range: l
        values:
          floor: { keys: { ver: "{floor}" } }''')}''');
      File('${dir.path}/cards.md').writeAsStringSync('');
      final ProcessResult locked = gate(<String>[
        'lock',
        '--model',
        'support.yaml',
        '--flutter',
        'cards.md',
        '--flutter-ref',
        'abc',
      ], cwd: dir.path);
      expect(locked.exitCode, 0, reason: '${locked.stderr}');
      final ProcessResult result =
          gate(<String>[...fixtureArgs('cell'), 'w/t/floor'], cwd: dir.path);
      expect(result.exitCode, 1);
      expect(lines(result.stderr),
          <String>['ERROR no-number: w/t/floor: the range "l" has no floor number']);
    });

    test('an id that is no cell exits 1', () {
      final ProcessResult result =
          gate(<String>[...fixtureArgs('cell'), 'web/nonsense']);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('no such cell'));
    });
  });
}
