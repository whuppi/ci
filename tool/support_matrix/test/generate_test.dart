import 'package:test/test.dart';

import 'package:support_matrix/src/generate.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/releases.dart';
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

/// The matrix line of each row in [block], in order.
List<String> rowLines(String block) => <String>[
      for (final String line in block.split('\n'))
        if (line.startsWith('          - { ')) line,
    ];

/// The one matrix line of [block] that contains [text].
String lineWith(String block, String text) =>
    rowLines(block).singleWhere((String line) => line.contains(text));

/// The id of the job that holds [line] in [block].
/// The matrix line's runner field of [label]: the plan's runner at a literal index.
String planRunner(String label, String rest) =>
    'runner: "\${{ fromJSON(needs.plan.outputs.runners)[\'$label\'] }}", $rest';

String jobOf(String block, String line) {
  String job = '';
  for (final String text in block.split('\n')) {
    if (text.startsWith('  rows-') && text.endsWith(':')) {
      job = text.substring(2, text.length - 1);
    }
    if (text == line) {
      return job;
    }
  }
  throw StateError('no line in the block: $line');
}

void main() {
  group('the fixture blocks equal the golden files', () {
    final Model model = fixtureModel();
    final Generated generated = generateBlocks(model, deriveRows(model, fixtureLock()).rows,
        fixtureLock(), null, fixture('row-steps.yml'), systemReleasesOfTool('.'));

    test('no problem', () {
      expect(generated.problems, isEmpty);
      expect(generated.blocks.keys, <String>[
        'rows',
        'strangers-rows',
        'runner-labels',
        'fast',
        'make-check',
        'readme',
      ]);
    });

    for (final String name in <String>[
      'rows',
      'runner-labels',
      'fast',
      'make-check',
      'readme',
    ]) {
      test(name, () {
        expect(generated.blocks[name], golden(name == 'rows' ? 'rows-block' : name));
      });
    }
  });

  test('a row without arguments has no args key', () {
    final Generated generated = generateOf(smallModel(
      rows: <String>[smallRow('a1', 'b1', 'c1'), smallRow('a2', 'b1', 'c1')],
    ));
    final List<String> lines = rowLines(generated.blocks['rows']!);
    expect(lines.first, isNot(contains('args:')));
    expect(lines.last, contains('args: "A=a2"'));
    expect(lines.first, endsWith('timeout_minutes: 5, job_timeout_minutes: 9, class: base }'));
  });

  test('rows sit in the job of their class, and a class without rows has no job', () {
    final Generated generated = generateOf(smallModel(
      runners: '''
  m1: { title: here, at: { where: here } }
  m2: { title: there, at: { where: here } }''',
      rows: <String>[
        smallRow('a1', 'b1', 'c1'),
        smallRow('a1', 'b1', 'c1', runner: 'm2'),
      ],
    ));
    final String block = generated.blocks['rows']!;
    final String base = lineWith(block, planRunner('m1', 'make: t'));
    final String portability = lineWith(block, planRunner('m2', 'make: t'));
    expect(jobOf(block, base), 'rows-base');
    expect(jobOf(block, portability), 'rows-portability');
    expect(block, isNot(contains('  rows-pairwise:')));
    expect(block, isNot(contains('  rows-ahead:')));
  });

  test('a row that is not a walk row sits in its class job, also on a scarce runner', () {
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
    final String block = generated.blocks['rows']!;
    expect(jobOf(block, lineWith(block, planRunner('m1', 'make: t'))), 'rows-base');
    expect(jobOf(block, lineWith(block, planRunner('m2', 'make: t'))), 'rows-base');
    expect(block, isNot(contains('rows-base-one-at-a-time')));
  });

  test('a walk row sits in the one-at-a-time job of its class, on a scarce runner', () {
    final Model model = parseModel(smallModel(
      runners: '''
  m1: { title: here, at: { where: here } }
  m2: { title: there, at: { where: here }, scarce: "the machines run out" }''',
    ));
    final Generated generated = generateBlocks(model, <RunRow>[
      smallRunRow('a1', 'm2', walked: true, rowClass: RowClass.pairwise),
    ]);
    expect(generated.problems, isEmpty);
    final String block = generated.blocks['rows']!;
    final String line = lineWith(block, planRunner('m2', 'make: t, args: "A=a1"'));
    expect(line, endsWith(', timeout_minutes: 5, job_timeout_minutes: 9, class: pairwise }'));
    expect(jobOf(block, line), 'rows-pairwise-one-at-a-time');
    expect(block, contains('      max-parallel: 1\n'));
  });

  test('a walk row sits in the one-at-a-time job whatever its runner', () {
    final Model model = parseModel(smallModel(
      runners: '''
  m1: { title: here, at: { where: here } }
  m2: { title: there, at: { where: here }, scarce: "the machines run out" }''',
    ));
    final Generated generated = generateBlocks(model, <RunRow>[
      smallRunRow('a1', 'm1', walked: true, rowClass: RowClass.pairwise),
    ]);
    final String block = generated.blocks['rows']!;
    expect(jobOf(block, lineWith(block, planRunner('m1', 'make: t, args: "A=a1"'))),
        'rows-pairwise-one-at-a-time');
    expect(block, isNot(contains('rows-base')));
  });

  test('a row takes its check\'s timeout_minutes and says it in its job', () {
    final Generated generated = generateOf(smallModel(
      checks: '  t: { group: pkg, title: T, world: w, timeout_minutes: 7 }',
      rows: <String>['{ cell: w/t/a1/b1/c1, runner: m1 }'],
    ));
    expect(generated.problems, isEmpty);
    final String block = generated.blocks['rows']!;
    expect(lineWith(block, 'make: t'), endsWith(', timeout_minutes: 7, job_timeout_minutes: 11, class: base }'));
    expect(block, contains('    timeout-minutes: \${{ matrix.job_timeout_minutes }}\n'));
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
