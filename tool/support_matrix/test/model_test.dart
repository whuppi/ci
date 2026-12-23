import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

void expectPath(String yaml, String path) {
  expect(
    () => parseModel(yaml),
    throwsA(
      isA<FormatException>().having(
        (FormatException e) => e.message,
        'message',
        startsWith(path),
      ),
    ),
    reason: 'path $path',
  );
}

void main() {
  group('parseModel reads the fixture', () {
    final Model model = fixtureModel();

    test('runners, generated, roadmap and worlds in file order', () {
      expect(model.roadmap, 'docs/CAPABILITY_ROADMAP.md');
      expect(model.generated,
          <String>['full-test.yml', 'ci.yml', 'Makefile', 'README.md']);
      expect(model.runners['macos-15']!.title, 'macos-arm64');
      expect(model.runners['macos-15']!.at, <String, String>{
        'where': 'macos',
        'system': 'macos',
        'cpu': 'arm64',
        'host': 'macos',
      });
      expect(model.runners['macos-15']!.versions, <String, String>{'dart-macos': '15'});
      expect(model.runners['windows-2025-vs2026']!.versions, isEmpty);
      expect(model.worlds.map((World w) => w.name),
          <String>['web', 'app', 'native']);
      expect(model.rows, hasLength(16));
      expect(model.rows.first.cell, 'web/test-web/chrome/linux/newest/normal/js');
      expect(model.rows[2].timeoutMinutes, 40);
    });

    test('checks keep file order and their keys', () {
      expect(model.checks.keys, <String>[
        'lint-shell',
        'analyze',
        'test-guards',
        'test-unit',
        'test-web',
        'test-example',
        'test-stress',
        'test-example-android',
        'test-example-device',
      ]);
      expect(model.checks['test-web']!.world, 'web');
      expect(model.checks['test-stress']!.notInCheck, contains('Checks'));
      expect(model.checks['test-example-device']!.isLocal, isTrue);
      expect(model.checks['test-unit']!.isLocal, isFalse);
    });

    test('a factor keeps its values, labels, capabilities and source', () {
      final World web = model.worlds.first;
      expect(web.factors.map((Factor f) => f.name),
          <String>['check', 'browser', 'where', 'version', 'variant', 'compiler']);
      expect(web.factors.first.from, FactorSource.check);
      expect(web.factors.first.valueNames, <String>['test-web']);
      final Factor browser = web.factors[1];
      expect(browser.valueNames, <String>['chrome', 'firefox', 'safari']);
      expect(browser.arg, 'BROWSER');
      expect(browser.values.last.title, 'Safari');
      expect(browser.values.last.capabilities, <String, String>{'safari': 'true'});
      expect(web.factors[2].from, FactorSource.runner);
      expect(web.factors[4].values.first.capabilities, isEmpty);
      expect(web.factors[4].values.first.title, 'normal');
      final World native = model.worlds.last;
      expect(native.factors.first.valueNames,
          <String>['test-unit', 'test-example', 'test-stress']);
      expect(native.factors[3].from, FactorSource.free);
      expect(native.factors[3].arg, isNull);
    });

    test('rules, never, independent and all_combinations', () {
      final World web = model.worlds.first;
      expect(web.rules, hasLength(5));
      expect(web.rules.first.verdict, Verdict.todo);
      expect(web.rules.first.restsOn, isEmpty);
      expect(web.rules[1].roadmap, 'Phone browsers');
      expect(web.never.single.at.at['where'], <String>{'linux', 'windows', 'android'});
      final World native = model.worlds.last;
      expect(native.independent.single.factors, <String>{'cpu', 'fs'});
      expect(native.allCombinations.single, <String>{'check', 'system'});
      expect(native.rules, hasLength(1));
    });
  });

  test('a scalar that is not text is read as its text', () {
    final World world = parseModel(smallModel(
      factors: '''
      a: { arg: A, values: [1, 2.5, true] }''',
      extra: '''
    never:
      - { at: { a: 1 }, why: one never exists }''',
    )).worlds.single;
    expect(world.factors.last.valueNames, <String>['1', '2.5', 'true']);
    expect(world.never.single.at.at['a'], <String>{'1'});
  });

  test('a check\'s at narrows the space with one never per factor', () {
    final World world = parseModel(smallModel(
      checks: '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, at: { a: a1, b: b2 } }',
    )).worlds.single;
    expect(world.never, hasLength(2));
    expect(world.never.map((Never n) => n.why).toSet(), <String>{'t runs only at a=a1, b=b2'});
  });

  group('parseModel refuses, naming the path', () {
    test('a missing top key', () {
      expectPath('worlds: {}', 'runners');
    });
    test('an unknown top key', () {
      expectPath('${smallModel()}zzz: 1\n', 'zzz');
    });
    test('unread is read as a list of patterns', () {
      expect(parseModel('${smallModel()}unread: ["*.md", "docs/"]\n').unread,
          <String>['*.md', 'docs/']);
      expect(parseModel(smallModel()).unread, isNull);
    });
    test('unread that is not a list of non-empty patterns', () {
      expectPath('${smallModel()}unread: a\n', 'unread');
      expectPath('${smallModel()}unread: [1]\n', 'unread[0]');
      expectPath('${smallModel()}unread: [""]\n', 'unread[0]');
    });
    test('unread patterns are kept as written; check matches them against the tracked files', () {
      expect(parseModel('${smallModel()}unread: [".github/workflows/*.yml"]\n').unread,
          <String>['.github/workflows/*.yml']);
    });
    test('a model with paths is refused, and unread is named as its replacement', () {
      expectPath('paths:\n  code: [lib]\n${smallModel()}', 'paths: replaced by unread:');
    });
    test('a mistyped runners map', () {
      expectPath('runners: [a]\nchecks: {}\nworlds: {}', 'runners');
    });
    test('a runner without a title', () {
      expectPath(
        smallModel(runners: '  m1: { at: { where: here } }'),
        'runners.m1.title',
      );
    });
    test('an unknown key in a world', () {
      expectPath(smallModel(extra: '    zzz: 1'), 'worlds.w.zzz');
    });
    test('a world that no check names', () {
      expectPath(
        smallModel(checks: '  t: { group: pkg, title: T, timeout_minutes: 5 }'),
        'worlds.w',
      );
    });
    test('on_forks is a flag of a check whose permissions write', () {
      const String write = 't: { group: pkg, title: T, world: w, timeout_minutes: 5, '
          'permissions: { packages: write }, permissions_why: "x", on_forks: true }';
      expect(parseModel(smallModel(checks: '  $write')).checks['t']!.onForks, isTrue);
      expect(parseModel(smallModel()).checks['t']!.onForks, isFalse);
      expectPath(
          smallModel(checks: '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, on_forks: true }'),
          'checks.t.on_forks');
      expectPath(
          smallModel(
              checks: '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, '
                  'permissions: { contents: read }, permissions_why: "x", on_forks: true }'),
          'checks.t.on_forks');
      expectPath(
          smallModel(
              checks: '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, '
                  'permissions: { packages: write }, permissions_why: "x", on_forks: yes-please }'),
          'checks.t.on_forks');
    });

    test('a check that states permissions says why, and a check with no permissions has no why', () {
      expectPath(
        smallModel(
            checks: '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, permissions: { packages: write } }'),
        'checks.t.permissions_why',
      );
      expectPath(
        smallModel(
            checks: '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, permissions_why: "x" }'),
        'checks.t.permissions_why',
      );
    });
    test('a world with two check factors', () {
      expectPath(
        smallModel(factors: '      other: { from: check }'),
        'worlds.w.factors',
      );
    });
    test('a world without a check factor', () {
      expectPath(
        smallModel().replaceFirst('      check: { from: check }\n', ''),
        'worlds.w.factors',
      );
    });
    test('a from that is none of the two', () {
      expectPath(
        smallModel(factors: '      a: { values: [a1], from: sky }'),
        'worlds.w.factors.a.from',
      );
    });
    test('the old from forms', () {
      expectPath(
        smallModel(factors: '      a: { values: [a1], from: machine }'),
        'worlds.w.factors.a.from',
      );
    });
    test('from together with arg', () {
      expectPath(
        smallModel(factors: '      a: { values: [a1], from: runner, arg: A }'),
        'worlds.w.factors.a.arg',
      );
    });
    test('from: check with values', () {
      expectPath(
        smallModel().replaceFirst(
          '      check: { from: check }',
          '      check: { from: check, values: [t] }',
        ),
        'worlds.w.factors.check.values',
      );
    });
    test('from: check with a range', () {
      final String text = '${smallModel().trimRight()}\n'
              'ranges:\n  r: { stated: "1, 2", arch: x, source: s }\n'
          .replaceFirst(
        '      check: { from: check }',
        '      check: { from: check, range: r }',
      );
      expect(
        () => parseModel(text),
        throwsA(isA<FormatException>().having(
          (FormatException e) => e.message,
          'message',
          'worlds.w.factors.check.range: a from: check factor has no range',
        )),
      );
    });
    test('a factor without values', () {
      expectPath(
        smallModel(factors: '      a: { arg: A }'),
        'worlds.w.factors.a.values',
      );
    });
    test('a factor with empty values', () {
      expectPath(
        smallModel(factors: '      a: { values: [] }'),
        'worlds.w.factors.a.values',
      );
    });
    test('a duplicate value', () {
      expectPath(
        smallModel(factors: '      a: { values: [x, x] }'),
        'worlds.w.factors.a.values',
      );
    });
    test('an unknown key in a factor', () {
      expectPath(
        smallModel(factors: '      a: { values: [x], zzz: 1 }'),
        'worlds.w.factors.a.zzz',
      );
    });
    test('an unknown key in a value', () {
      expectPath(
        smallModel(factors: '      a: { values: { x: { zzz: 1 } } }'),
        'worlds.w.factors.a.values.x.zzz',
      );
    });
    test('a never naming a missing factor', () {
      expectPath(
        smallModel(extra: '    never:\n      - { at: { zz: a1 }, why: x }'),
        'worlds.w.never[0].at.zz',
      );
    });
    test('a never naming a missing value', () {
      expectPath(
        smallModel(extra: '    never:\n      - { at: { a: a9 }, why: x }'),
        'worlds.w.never[0].at.a',
      );
    });
    test('a never with an empty why', () {
      expectPath(
        smallModel(extra: '    never:\n      - { at: { a: a1 }, why: "" }'),
        'worlds.w.never[0].why',
      );
    });
    test('a rule with a by naming a missing value', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: x, rests_on: { b: b9 } }'''),
        'worlds.w.verdicts[0].rests_on.b',
      );
    });
    test('a rule with a by naming a missing factor', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: x, rests_on: { zz: b1 } }'''),
        'worlds.w.verdicts[0].rests_on.zz',
      );
    });
    test('a rule proven by run', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, verdict: tested, why: x }'''),
        'worlds.w.verdicts[0].verdict',
      );
    });
    test('a rule proven by covered', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, verdict: covered, why: x }'''),
        'worlds.w.verdicts[0].verdict',
      );
    });
    test('a rule whose verdict is no verdict', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, verdict: maybe, why: x }'''),
        'worlds.w.verdicts[0].verdict',
      );
    });
    test('a rule with an empty why', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: " " }'''),
        'worlds.w.verdicts[0].why',
      );
    });
    test('a todo rule without a roadmap', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, verdict: todo, why: x }'''),
        'worlds.w.verdicts[0].roadmap',
      );
    });
    test('a roadmap line on a rule that is not todo', () {
      expect(
        () => parseModel(smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, verdict: argued, why: x, roadmap: Some item }''')),
        throwsA(isA<FormatException>().having(
          (FormatException e) => e.message,
          'message',
          'worlds.w.verdicts[0].roadmap: only a todo rule has a roadmap line',
        )),
      );
    });
    test('a rule without at', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { verdict: argued, why: x }'''),
        'worlds.w.verdicts[0].at',
      );
    });
    test('an independent of three factors', () {
      expectPath(
        smallModel(extra: '''
    independent:
      - { factors: [a, b, c], why: x }'''),
        'worlds.w.independent[0].factors',
      );
    });
    test('an independent of one factor twice', () {
      expectPath(
        smallModel(extra: '''
    independent:
      - { factors: [a, a], why: x }'''),
        'worlds.w.independent[0].factors',
      );
    });
    test('an independent naming a missing factor', () {
      expectPath(
        smallModel(extra: '''
    independent:
      - { factors: [a, zz], why: x }'''),
        'worlds.w.independent[0].factors[1]',
      );
    });
    test('an all_combinations naming a missing factor', () {
      expectPath(
        smallModel(extra: '''
    all_combinations:
      - [a, zz]'''),
        'worlds.w.all_combinations[0][1]',
      );
    });
    test('a check naming a world that does not exist', () {
      expectPath(
        smallModel(checks: '''
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
  u: { group: pkg, title: U, world: nowhere, timeout_minutes: 5 }'''),
        'checks.u.world',
      );
    });
    test('a check with paths is refused, and unread is named as its replacement', () {
      expectPath(
        smallModel(
            checks:
                '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, paths: [code] }'),
        'checks.t.paths',
      );
    });
    test('a check\'s at naming a factor its world lacks', () {
      expectPath(
        smallModel(
            checks:
                '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, at: { zz: a1 } }'),
        'checks.t.at.zz',
      );
    });
    test('a check\'s at naming a value its world lacks', () {
      expectPath(
        smallModel(
            checks:
                '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, at: { a: a9 } }'),
        'checks.t.at.a',
      );
    });
    test('a check\'s at without a world', () {
      expectPath(
        smallModel(checks: '''
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
  u: { group: pkg, title: U, timeout_minutes: 5, at: { a: a1 } }'''),
        'checks.u.at',
      );
    });
    test('a check without kind', () {
      expectPath(
        smallModel(checks: '''
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
  u: { title: U, timeout_minutes: 5 }'''),
        'checks.u.group',
      );
    });
    test('a check without title', () {
      expectPath(
        smallModel(checks: '''
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
  u: { group: pkg, timeout_minutes: 5 }'''),
        'checks.u.title',
      );
    });
    test('a check without timeout_minutes is refused with its path', () {
      expectPath(
        smallModel(checks: '''
  u: { group: pkg, title: U, world: w }'''),
        'checks.u.timeout_minutes',
      );
    });
    test('a local check needs no timeout_minutes of its own', () {
      final Model model = parseModel(smallModel(checks: '''
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
  u: { local: needs a phone }'''));
      expect(model.checks['t']!.timeoutMinutes, 5);
      expect(model.checks['u']!.timeoutMinutes, 0);
    });
    test('a check with a timeout_minutes that is not a number', () {
      expectPath(
        smallModel(checks: '''
  t: { group: pkg, title: T, world: w, timeout_minutes: soon }'''),
        'checks.t.timeout_minutes',
      );
    });
    test('a local check with another key', () {
      expectPath(
        smallModel(checks: '''
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
  u: { local: needs a phone, timeout_minutes: 5 }'''),
        'checks.u.timeout_minutes',
      );
    });
    test('an unknown key in a check', () {
      expectPath(
        smallModel(
            checks: '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, zzz: 1 }'),
        'checks.t.zzz',
      );
    });
    test('a row without a cell', () {
      expectPath(
        smallModel(rows: <String>['{ runner: m1, timeout_minutes: 5 }']),
        'rows[0].cell',
      );
    });
    test('a row without a timeout_minutes keeps none in the model', () {
      final Model model =
          parseModel(smallModel(rows: <String>['{ cell: w/t/a1/b1/c1, runner: m1 }']));
      expect(model.rows.single.timeoutMinutes, isNull);
    });

    test('a row with a timeout_minutes that is not a number', () {
      expectPath(
        smallModel(rows: <String>['{ cell: w/t/a1/b1/c1, runner: m1, timeout_minutes: x }']),
        'rows[0].timeout_minutes',
      );
    });
  });
}
