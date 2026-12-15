import 'package:test/test.dart';

import 'package:support_matrix/src/coverage.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/space.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

const Set<String> fourRows = <String>{
  'w/t/a1/b1/c1',
  'w/t/a1/b2/c2',
  'w/t/a2/b1/c2',
  'w/t/a2/b2/c1',
};

World small([String extra = '']) =>
    parseModel(smallModel(extra: extra)).worlds.single;

Set<String> coveredIds(World world, Set<String> runIds) {
  final List<Cell> cells = existing(world);
  final Coverage coverage = Coverage(world, cells, runIds);
  return <String>{
    for (final Cell cell in cells)
      if (coverage.covered(cell)) cell.id,
  };
}

void main() {
  test('four rows that cover every pair cover all eight cells', () {
    final World world = small();
    final List<Cell> cells = existing(world);
    final Coverage coverage = Coverage(world, cells, fourRows);
    for (final Cell cell in cells) {
      expect(fourRows.contains(cell.id) || coverage.covered(cell), isTrue,
          reason: cell.id);
    }
    expect(coveredIds(world, fourRows), hasLength(8));
  });

  test('without the last row exactly three cells lose covered', () {
    final World world = small();
    final Set<String> three = <String>{...fourRows}..remove('w/t/a2/b2/c1');
    final Set<String> before = coveredIds(world, fourRows);
    final Set<String> after = coveredIds(world, three);
    // Left: a1/b1/c2 only. Lost: a1/b2/c1 (pair b2 c1), a2/b1/c1 (pair a2 c1),
    // a2/b2/c2 (pair a2 b2); a2/b2/c1 was a row and is neither run nor covered.
    expect(before.difference(after), <String>{
      'w/t/a1/b2/c1',
      'w/t/a2/b1/c1',
      'w/t/a2/b2/c2',
      'w/t/a2/b2/c1',
    });
    expect(after, <String>{'w/t/a1/b1/c2', 'w/t/a1/b1/c1', 'w/t/a1/b2/c2', 'w/t/a2/b1/c2'});
  });

  test('independent factors stop counting their pair', () {
    const Set<String> three = <String>{'w/t/a1/b1/c1', 'w/t/a1/b2/c2', 'w/t/a2/b1/c2'};
    expect(coveredIds(small(), three), isNot(contains('w/t/a1/b2/c1')));
    final World free = small('''
    independent:
      - { factors: [b, c], why: no link }''');
    expect(coveredIds(free, three), contains('w/t/a1/b2/c1'));
    expect(coveredIds(free, three), isNot(contains('w/t/a2/b2/c2')));
  });

  group('suggest', () {
    test('every existing cell is run or covered after the cells it returns', () {
      final World world = small();
      final List<Cell> cells = existing(world);
      const Set<String> first = <String>{'w/t/a1/b1/c1'};
      final List<Cell> added = suggest(world, cells, first);
      expect(added, isNotEmpty);
      final Set<String> run = <String>{...first, ...added.map((Cell c) => c.id)};
      final Coverage coverage = Coverage(world, cells, run);
      for (final Cell cell in cells) {
        expect(run.contains(cell.id) || coverage.covered(cell), isTrue,
            reason: cell.id);
      }
    });

    test('a second call returns the same list', () {
      final World world = small();
      final List<Cell> cells = existing(world);
      const Set<String> first = <String>{'w/t/a1/b1/c1'};
      expect(suggest(world, cells, first).map((Cell c) => c.id).toList(),
          suggest(world, cells, first).map((Cell c) => c.id).toList());
    });

    test('takes the earliest cell on a tie and nothing when all is shown', () {
      final World world = small();
      final List<Cell> cells = existing(world);
      expect(suggest(world, cells, const <String>{}).first.id, 'w/t/a1/b1/c1');
      expect(suggest(world, cells, fourRows), isEmpty);
    });

    test('leaves out the cells a rule already judges', () {
      final World judged = small('''
    verdicts:
      - { at: { a: a2 }, verdict: argued, why: fine }''');
      final List<Cell> added =
          suggest(judged, existing(judged), const <String>{'w/t/a1/b1/c1'});
      expect(added, isNotEmpty);
      for (final Cell cell in added) {
        expect(cell.value('a'), 'a1', reason: cell.id);
      }
      // The three cells of a1 that are not run are all it takes: b2/c2 meets
      // the most pairs, then b1/c2 and b2/c1 meet one each.
      expect(added.map((Cell c) => c.id).toList(),
          <String>['w/t/a1/b2/c2', 'w/t/a1/b1/c2', 'w/t/a1/b2/c1']);
    });

    test('honours independent pairs', () {
      final World free = small('''
    independent:
      - { factors: [b, c], why: no link }
      - { factors: [a, c], why: no link }''');
      // Only the pair (a, b) counts: its four value pairs need four cells,
      // and one is already run.
      final List<Cell> added =
          suggest(free, existing(free), const <String>{'w/t/a1/b1/c1'});
      expect(added, hasLength(3));
    });
  });

  group('groupProblems', () {
    test('names a group combination that no run cell has', () {
      final World world = small('''
    all_combinations:
      - [a, b]''');
      final Coverage coverage =
          Coverage(world, existing(world), const <String>{'w/t/a1/b1/c1'});
      final List<Problem> problems = coverage.groupProblems();
      expect(problems.map((Problem p) => p.kind).toSet(), <String>{'group-not-run'});
      expect(problems, hasLength(3));
      expect(problems.map((Problem p) => p.message),
          contains(contains('a=a2, b=b2')));
    });

    test('is empty when every occurring combination is run', () {
      final World world = small('''
    all_combinations:
      - [a, b]''');
      final Coverage coverage = Coverage(world, existing(world), fourRows);
      expect(coverage.groupProblems(), isEmpty);
    });

    test('ignores combinations that no existing cell has', () {
      final World world = small('''
    never:
      - { at: { a: a2, b: b2 }, why: gone }
    all_combinations:
      - [a, b]''');
      final Coverage coverage = Coverage(
        world,
        existing(world),
        const <String>{'w/t/a1/b1/c1', 'w/t/a1/b2/c1', 'w/t/a2/b1/c1'},
      );
      expect(coverage.groupProblems(), isEmpty);
    });
  });
}
