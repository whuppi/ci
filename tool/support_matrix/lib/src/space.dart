/// Computes the cells of a world.
library;

import 'types.dart';

/// Every combination of the world's factor values, the last factor varying
/// fastest.
List<Cell> combinations(World world) {
  List<List<String>> product = <List<String>>[<String>[]];
  for (final Factor factor in world.factors) {
    product = <List<String>>[
      for (final List<String> prefix in product)
        for (final String value in factor.valueNames) <String>[...prefix, value],
    ];
  }
  return <Cell>[for (final List<String> values in product) Cell(world, values)];
}

/// The combinations that no `never` region holds for.
List<Cell> existing(World world) {
  return <Cell>[
    for (final Cell cell in combinations(world))
      if (!world.never.any((Never never) => never.at.holds(cell))) cell,
  ];
}
