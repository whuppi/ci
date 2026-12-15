import 'package:test/test.dart';

import 'package:support_matrix/src/generate.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

Generated generateOf(String yaml) {
  final Model model = parseModel(yaml);
  return generateBlocks(model, deriveRows(model).rows);
}

/// A base row of the check `t` on [runner], with argument `A=[value]`, as a
/// table's row would be made; [walked] says whether it is a walk row.
RunRow smallRunRow(String value, String runner,
        {required bool walked, RowClass rowClass = RowClass.base}) =>
    RunRow(
    'check: row $value ($runner)',
    rowClass,
    runner,
    't',
    <String>['A=$value'],
    const <String, String>{},
    5,
    <String>['w/t/$value/b1/c1'],
    walked);

void main() {
  group('the fixture blocks equal the golden files', () {
    final Model model = fixtureModel();
    final Generated generated =
        generateBlocks(model, deriveRows(model, fixtureLock()).rows, fixtureLock());

    test('no problem', () {
      expect(generated.problems, isEmpty);
      expect(generated.blocks.keys, <String>[
        'matrix-base',
        'matrix-portability',
        'matrix-portability-one-at-a-time',
        'matrix-pairwise',
        'matrix-pairwise-one-at-a-time',
        'matrix-ahead',
        'matrix-ahead-one-at-a-time',
        'matrix-sample',
        'matrix-sample-one-at-a-time',
        'fast',
        'make-check',
        'readme',
      ]);
    });

    for (final String name in <String>[
      'matrix-base',
      'matrix-portability',
      'matrix-pairwise',
      'matrix-ahead',
      'fast',
      'make-check',
      'readme',
    ]) {
      test(name, () {
        expect(generated.blocks[name], golden(name));
      });
    }
  });

  test('a row without arguments has no args key', () {
    final Generated generated = generateOf(smallModel(
      rows: <String>[smallRow('a1', 'b1', 'c1'), smallRow('a2', 'b1', 'c1')],
    ));
    final List<String> lines =
        generated.blocks['matrix-base']!.trimRight().split('\n');
    expect(lines.first, isNot(contains('args:')));
    expect(lines.last, contains('args: "A=a2"'));
    expect(lines.first, endsWith('timeout_minutes: 5, class: base }'));
  });

  test('rows sit in the block of their class, and a class without rows has no lines', () {
    final Generated generated = generateOf(smallModel(
      runners: '''
  m1: { title: here, at: { where: here } }
  m2: { title: there, at: { where: here } }''',
      rows: <String>[
        smallRow('a1', 'b1', 'c1'),
        smallRow('a1', 'b1', 'c1', runner: 'm2'),
      ],
    ));
    expect(generated.blocks['matrix-base'],
        contains('runner: m1, make: t, timeout_minutes: 5, class: base }'));
    expect(generated.blocks['matrix-portability'],
        contains('runner: m2, make: t, timeout_minutes: 5, class: portability }'));
    expect(generated.blocks['matrix-base'], isNot(contains('runner: m2')));
    expect(generated.blocks['matrix-pairwise'], '');
    expect(generated.blocks['matrix-ahead'], '');
  });

  test('a row that is not a walk row sits in its class block, also on a scarce runner', () {
    final Model model = parseModel(smallModel(
      runners: '''
  m1: { title: here, at: { where: here } }
  m2: { title: there, at: { where: here }, scarce: "the machines run out" }''',
    ));
    final Generated generated = generateBlocks(model, <RunRow>[
      smallRunRow('a1', 'm1', walked: false),
      smallRunRow('a2', 'm2', walked: false),
    ]);
    expect(generated.problems, isEmpty);
    expect(generated.blocks['matrix-base'],
        contains('runner: m1, make: t, args: "A=a1", timeout_minutes: 5, class: base }'));
    expect(generated.blocks['matrix-base'],
        contains('runner: m2, make: t, args: "A=a2", timeout_minutes: 5, class: base }'));
    expect(generated.blocks.containsKey('matrix-base-one-at-a-time'), isFalse);
    expect(generated.blocks['matrix-portability-one-at-a-time'], '');
  });

  test('a walk row sits in the one-at-a-time block of its class, on a scarce runner', () {
    final Model model = parseModel(smallModel(
      runners: '''
  m1: { title: here, at: { where: here } }
  m2: { title: there, at: { where: here }, scarce: "the machines run out" }''',
    ));
    final Generated generated = generateBlocks(model, <RunRow>[
      smallRunRow('a1', 'm2', walked: true, rowClass: RowClass.pairwise),
    ]);
    expect(generated.problems, isEmpty);
    expect(generated.blocks['matrix-pairwise-one-at-a-time'],
        contains('runner: m2, make: t, args: "A=a1", timeout_minutes: 5, class: pairwise }'));
    expect(generated.blocks['matrix-base'], '');
  });

  test('a walk row sits in the one-at-a-time block whatever its runner', () {
    final Model model = parseModel(smallModel(
      runners: '''
  m1: { title: here, at: { where: here } }
  m2: { title: there, at: { where: here }, scarce: "the machines run out" }''',
    ));
    final Generated generated = generateBlocks(model, <RunRow>[
      smallRunRow('a1', 'm1', walked: true, rowClass: RowClass.pairwise),
    ]);
    expect(generated.blocks['matrix-pairwise-one-at-a-time'],
        contains('runner: m1, make: t, args: "A=a1", timeout_minutes: 5, class: pairwise }'));
    expect(generated.blocks['matrix-base'], '');
  });

  test('a row takes its check\'s timeout_minutes and says it in its block', () {
    final Generated generated = generateOf(smallModel(
      checks: '  t: { group: pkg, title: T, world: w, timeout_minutes: 7 }',
      rows: <String>['{ cell: w/t/a1/b1/c1, runner: m1 }'],
    ));
    expect(generated.problems, isEmpty);
    expect(generated.blocks['matrix-base'], endsWith(', timeout_minutes: 7, class: base }\n'));
  });

  test('a fast line carries no paths field, and a model without unread has no unread block', () {
    final Generated generated = generateOf('''
runners:
  m1: { title: here, at: { where: here } }
checks:
  lint: { group: static, title: Lint, timeout_minutes: 5 }
worlds: {}
''');
    expect(generated.blocks['fast'],
        '- { name: "Lint", make: lint, unread: keep, timeout_minutes: 5 }\n');
    expect(generated.blocks.containsKey('unread'), isFalse);
    expect(generated.blocks.containsKey('paths'), isFalse);
  });

  test('a fast line of a check with inner_limit_seconds carries SLOWDOWN and one expiry of the bound', () {
    final Generated generated = generateOf('''
runners:
  m1: { title: here, at: { where: here }, slowdown: 6 }
checks:
  unit: { group: static, title: Unit, timeout_minutes: 20, inner_limit_seconds: 60 }
worlds: {}
''');
    expect(generated.blocks['fast'],
        '- { name: "Unit", make: unit, args: "SLOWDOWN=6", unread: keep, timeout_minutes: 26 }\n');
  });

  test('a fast line of a static check keeps the unread files', () {
    final Generated generated = generateOf('''
runners:
  m1: { title: here, at: { where: here } }
checks:
  guards: { group: static, title: Guards, timeout_minutes: 5 }
worlds: {}
''');
    expect(generated.blocks['fast'],
        '- { name: "Guards", make: guards, unread: keep, timeout_minutes: 5 }\n');
  });

  test('a fast line of a check with inner_limit_seconds on a first runner with no slowdown is no-slowdown', () {
    final Generated generated = generateOf('''
runners:
  m1: { title: here, at: { where: here } }
checks:
  unit: { group: static, title: Unit, timeout_minutes: 20, inner_limit_seconds: 60 }
worlds: {}
''');
    expect(generated.problems.map((Problem p) => p.kind), contains('no-slowdown'));
  });

  test('unread writes the key and one pattern per line, indented for the block scalar', () {
    final Generated generated = generateOf('${smallModel()}unread: ["*.md", "docs/"]\n');
    expect(generated.blocks['unread'], 'unread: |\n  *.md\n  docs/\n');
  });

  test('no-base-cell when the base cell does not exist, and the check has no fast line', () {
    final Generated generated = generateOf(smallModel(extra: '''
    never:
      - { at: { a: a1 }, why: gone }'''));
    expect(generated.problems.map((Problem p) => p.kind), <String>['no-base-cell']);
    expect(generated.problems.single.message, contains('w/t/a1/b1/c1'));
    expect(generated.blocks['fast'], '');
  });

  test('no-base-cell when the first runner has no value for a runner factor', () {
    final Generated generated = generateOf('''
runners:
  m1: { title: here, at: { other: x } }
checks:
  t: { group: pkg, title: T, world: w, timeout_minutes: 5 }
worlds:
  w:
    factors:
      check: { from: check }
      where: { from: runner, values: [here] }
''');
    expect(generated.problems.single.kind, 'no-base-cell');
    expect(generated.problems.single.message, contains('where'));
  });
}
