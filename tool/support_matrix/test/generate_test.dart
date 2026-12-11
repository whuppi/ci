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

void main() {
  group('the fixture blocks equal the golden files', () {
    final Model model = fixtureModel();
    final Generated generated =
        generateBlocks(model, deriveRows(model, fixtureLock()).rows, fixtureLock());

    test('no problem', () {
      expect(generated.problems, isEmpty);
      expect(generated.blocks.keys,
          <String>['matrix', 'fast', 'paths', 'make-check', 'readme']);
    });

    for (final String name in <String>[
      'matrix',
      'fast',
      'paths',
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
    final List<String> lines = generated.blocks['matrix']!.trimRight().split('\n');
    expect(lines.first, isNot(contains('args:')));
    expect(lines.last, contains('args: "A=a2"'));
    expect(lines.first, endsWith('timeout: 5, class: base }'));
  });

  test('a path set that lists a fixed path does not list it twice', () {
    final Generated generated = generateOf('''
runners:
  m1: { label: here, at: { where: here } }
paths:
  code: [lib/**, Makefile]
checks:
  lint: { kind: static, label: Lint, paths: [code], timeout: 5 }
worlds: {}
''');
    expect(generated.blocks['paths'], '''
code:
  - 'lib/**'
  - 'Makefile'
  - '.github/**'
  - 'tool/**'
''');
    expect(generated.blocks['fast'],
        '- { name: "Lint", make: lint, paths: "code", timeout: 5 }\n');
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
  m1: { label: here, at: { other: x } }
checks:
  t: { kind: pkg, label: T, world: w, timeout: 5 }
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
