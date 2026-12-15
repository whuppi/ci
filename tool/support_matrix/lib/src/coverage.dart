/// Pairwise coverage of a world by its run cells.
library;

import 'types.dart';

/// Which value pairs the run cells of a world show together.
class Coverage {
  /// Creates the coverage of [world], whose existing cells are [existing]
  /// and whose run cells are those with an id in [runIds].
  Coverage(this.world, this.existing, this.runIds)
      : pairs = _countingPairs(world),
        _seen = <String>{} {
    for (final Cell cell in existing) {
      if (runIds.contains(cell.id)) {
        for (final (int, int) pair in pairs) {
          _seen.add(_key(cell, pair));
        }
      }
    }
  }

  /// The world covered.
  final World world;

  /// Every existing cell of the world.
  final List<Cell> existing;

  /// The ids of the cells a CI row sits on.
  final Set<String> runIds;

  /// The factor pairs, as factor indexes, that count: all but the pairs an
  /// [Independent] names.
  final List<(int, int)> pairs;

  final Set<String> _seen;

  /// Whether every counted value pair of [cell] appears together in some run
  /// cell.
  bool covered(Cell cell) => unseen(cell).isEmpty;

  /// The counted factor pairs whose values in [cell] appear together in no
  /// run cell.
  List<(int, int)> unseen(Cell cell) => <(int, int)>[
        for (final (int, int) pair in pairs)
          if (!_seen.contains(_key(cell, pair))) pair,
      ];

  /// One `group-not-run` problem for each combination of a group's values that
  /// some existing cell has and no run cell has.
  List<Problem> groupProblems() {
    final List<Problem> problems = <Problem>[];
    for (final Set<String> group in world.allCombinations) {
      final List<int> indexes = <int>[
        for (int i = 0; i < world.factors.length; i++)
          if (group.contains(world.factors[i].name)) i,
      ];
      String combo(Cell cell) => indexes
          .map((int i) => '${world.factors[i].name}=${cell.values[i]}')
          .join(', ');
      final Set<String> run = <String>{
        for (final Cell cell in existing)
          if (runIds.contains(cell.id)) combo(cell),
      };
      final Set<String> reported = <String>{};
      for (final Cell cell in existing) {
        final String text = combo(cell);
        if (!run.contains(text) && reported.add(text)) {
          problems.add(Problem('group-not-run',
              '${world.name}: $text occurs in a cell but in no run cell'));
        }
      }
    }
    return problems;
  }
}

List<(int, int)> _countingPairs(World world) {
  final List<(int, int)> pairs = <(int, int)>[];
  for (int i = 0; i < world.factors.length; i++) {
    for (int j = i + 1; j < world.factors.length; j++) {
      final bool independent = world.independent.any((Independent d) =>
          d.factors.contains(world.factors[i].name) &&
          d.factors.contains(world.factors[j].name));
      if (!independent) {
        pairs.add((i, j));
      }
    }
  }
  return pairs;
}

String _key(Cell cell, (int, int) pair) =>
    '${pair.$1}=${cell.values[pair.$1]}|${pair.$2}=${cell.values[pair.$2]}';

/// Existing cells, in the order taken, that together show every value pair
/// some existing cell has and no run cell has.
///
/// A cell a rule of [world] already judges is neither taken nor counted: a
/// pair only such cells have is not asked for.
///
/// Greedy and deterministic: each step takes the cell that meets the most
/// still-unmet pairs, the earliest in [existing] on a tie.
List<Cell> suggest(World world, List<Cell> existing, Set<String> runIds) {
  final Coverage coverage = Coverage(world, existing, runIds);
  final List<Cell> open = <Cell>[
    for (final Cell cell in existing)
      if (!world.rules.any((Rule rule) => rule.at.holds(cell))) cell,
  ];
  final Set<String> unmet = <String>{};
  for (final Cell cell in open) {
    for (final (int, int) pair in coverage.pairs) {
      final String key = _key(cell, pair);
      if (!coverage._seen.contains(key)) {
        unmet.add(key);
      }
    }
  }
  final List<Cell> taken = <Cell>[];
  while (unmet.isNotEmpty) {
    Cell? best;
    int bestGain = 0;
    for (final Cell cell in open) {
      int gain = 0;
      for (final (int, int) pair in coverage.pairs) {
        if (unmet.contains(_key(cell, pair))) {
          gain++;
        }
      }
      if (gain > bestGain) {
        best = cell;
        bestGain = gain;
      }
    }
    if (best == null) {
      break;
    }
    taken.add(best);
    for (final (int, int) pair in coverage.pairs) {
      unmet.remove(_key(best, pair));
    }
  }
  return taken;
}
