import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';

/// A model whose one detected exception names the variant a2, with one row on
/// the cell [row] names.
Model modelWithRow(String row) => parseModel('''
roadmap: road.md
runners:
  m1: { label: here, at: { where: here } }
checks:
  t: { kind: pkg, label: T, world: w, timeout: 5 }
exceptions:
  - { call: Navigator.locks, how: detected, why: the code takes another path, variant: a2 }
worlds:
  w:
    factors:
      check: { from: check }
      a: { arg: A, values: [a1, a2] }
rows:
  - $row
''');

void main() {
  group('unrunExceptions', () {
    test('a detected exception whose variant no row runs is exception-unrun', () {
      final Model model = modelWithRow('{ cell: w/t/a1, runner: m1, timeout: 5 }');
      final List<Problem> problems = unrunExceptions(model, deriveRows(model).rows);
      expect(problems.map((Problem p) => p.kind), <String>['exception-unrun']);
      expect(problems.single.message, 'exceptions[0]: no row runs the variant a2');
    });

    test('a row on the variant clears the problem', () {
      final Model model = modelWithRow('{ cell: w/t/a2, runner: m1, timeout: 5 }');
      expect(unrunExceptions(model, deriveRows(model).rows), isEmpty);
    });
  });
}
