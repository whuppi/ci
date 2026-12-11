import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/space.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

void main() {
  test('the fixture worlds have the oracle sizes', () {
    final World web = fixtureWorld('web');
    final World native = fixtureWorld('native');
    expect(combinations(web), hasLength(180));
    expect(existing(web), hasLength(144));
    expect(combinations(native), hasLength(270));
    expect(existing(native), hasLength(168));
  });

  test('the last factor varies fastest and ids follow factor order', () {
    final World world = parseModel(smallModel()).worlds.single;
    final List<String> ids =
        combinations(world).map((Cell c) => c.id).toList();
    expect(ids, hasLength(8));
    expect(ids.first, 'w/t/a1/b1/c1');
    expect(ids[1], 'w/t/a1/b1/c2');
    expect(ids[2], 'w/t/a1/b2/c1');
    expect(ids.last, 'w/t/a2/b2/c2');
  });

  test('a never removes exactly the cells it holds for', () {
    final World world = parseModel(smallModel(extra: '''
    never:
      - { at: { a: a1, b: b2 }, why: gone }''')).worlds.single;
    final List<String> ids = existing(world).map((Cell c) => c.id).toList();
    expect(ids, hasLength(6));
    expect(ids, isNot(contains('w/t/a1/b2/c1')));
    expect(ids, isNot(contains('w/t/a1/b2/c2')));
    expect(ids, contains('w/t/a2/b2/c1'));
  });

  test('a cell compares by id and answers its values by factor', () {
    final World world = parseModel(smallModel()).worlds.single;
    final Cell one = Cell(world, <String>['t', 'a1', 'b2', 'c1']);
    final Cell two = Cell(world, <String>['t', 'a1', 'b2', 'c1']);
    expect(one, two);
    expect(one.hashCode, two.hashCode);
    expect(one.value('b'), 'b2');
    expect(() => one.value('zz'), throwsArgumentError);
  });

  test('a region holds only when every named factor matches', () {
    final World world = parseModel(smallModel()).worlds.single;
    const Region region = Region(<String, Set<String>>{
      'a': <String>{'a1'},
      'c': <String>{'c1', 'c2'},
    });
    expect(region.holds(Cell(world, <String>['t', 'a1', 'b1', 'c2'])), isTrue);
    expect(region.holds(Cell(world, <String>['t', 'a2', 'b1', 'c2'])), isFalse);
  });
}
