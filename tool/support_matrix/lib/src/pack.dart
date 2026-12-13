/// Groups a table factor's values into the packs one machine may walk.
///
/// A pack is a run of a packed factor's values, in table order, that stays under
/// every limit the model states for its costs. Costs are real units and carry the
/// same name as the limit that holds them: `minutes` is bounded by the check's
/// `timeout` less its `walk_margin_minutes`, every other cost by the runner's
/// `capacity` entry of the same name. The tool names no capability and no system
/// here: only these two units, which the table and the model pair up on their own.
library;

import 'dart:math' as math;

import 'types.dart';

/// Cost name to the greatest sum one pack may reach of that cost, with the
/// problems that stopped the pairing.
class Limits {
  /// Creates a limit set.
  const Limits(this.limits, this.problems);

  /// Cost name to its limit; empty when the model pairs nothing up.
  final Map<String, int> limits;

  /// The `pack-no-limit` and `pack-no-cost` problems.
  final List<Problem> problems;

  /// Whether the limits are usable.
  bool get ok => problems.isEmpty;
}

/// The packs of a factor, the problems of filling them, and the count the same
/// values fall into when a pack may take them in any order.
class Packed {
  /// Creates a packing.
  const Packed(this.packs, this.problems, this.withoutOrder);

  /// The packs, one group per row class, each in the table's order.
  final List<Pack> packs;

  /// The `pack-over-limit` problems.
  final List<Problem> problems;

  /// The packs when a pack may take the values in any order: the fewest the
  /// costs allow this way, so the price of names that read as ranges is on
  /// screen beside the ordered count.
  final int withoutOrder;
}

/// The limits [factor] works under on [runner] for [check].
///
/// A cost the model bounds nowhere is a `pack-no-limit` problem, and a limit no
/// cost of the packed table uses is a `pack-no-cost` problem: the first would
/// pack a cost by nothing, the second would state a fact of the model that
/// governs no row.
Limits packLimits(World world, Factor factor, Check check, Runner runner) {
  final String at = 'worlds.${world.name}.factors.${factor.name}';
  final List<Problem> problems = <Problem>[];
  final Map<String, int> limits = <String, int>{};
  final List<String> costs = factor.table?.cost ?? const <String>[];
  if (costs.isEmpty) {
    return Limits(limits, <Problem>[
      Problem('pack-no-limit',
          '$at.pack: the table names no cost column, so nothing bounds a pack'),
    ]);
  }
  for (final String cost in costs) {
    if (cost == minutesCost) {
      final int? margin = check.walkMargin;
      if (margin == null) {
        problems.add(Problem('pack-no-limit',
            'checks.${check.name}.walk_margin_minutes: $at costs $minutesCost, which no limit bounds; state the minutes a walk leaves of the check timeout (${check.timeout})'));
        continue;
      }
      if (check.timeout - margin <= 0) {
        problems.add(Problem('pack-no-limit',
            'checks.${check.name}: timeout ${check.timeout} less the walk margin $margin leaves no minutes for a pack'));
        continue;
      }
      limits[minutesCost] = check.timeout - margin;
    } else {
      final int? capacity = runner.capacity[cost];
      if (capacity == null) {
        problems.add(Problem('pack-no-limit',
            'runners.${runner.label}.capacity: $at costs $cost, which no limit bounds; state $cost beside the runner, or take the column out'));
        continue;
      }
      limits[cost] = capacity;
    }
  }
  for (final String cost in runner.capacity.keys) {
    if (!costs.contains(cost)) {
      problems.add(Problem('pack-no-cost',
          'runners.${runner.label}.capacity.$cost: $at costs no $cost, so the limit bounds nothing'));
    }
  }
  if (check.walkMargin != null && !costs.contains(minutesCost)) {
    problems.add(Problem('pack-no-cost',
        'checks.${check.name}.walk_margin_minutes: $at costs no $minutesCost, so the margin bounds nothing'));
  }
  return Limits(limits, problems);
}

/// The packs of [values], the lines of one runner in table order, under
/// [limits]: one group per row class, each filled until the next value would
/// pass a limit, then closed and a new one opened. Among the packings that keep
/// the table's order this fill uses the fewest machines.
///
/// A value over a limit on its own is a `pack-over-limit` problem and still
/// forms a pack of one, so one bad line names itself instead of hiding the rest
/// of the table.
Packed packValues(
  Factor factor,
  List<FactorValue> values,
  Map<String, int> limits,
) {
  final List<Problem> problems = <Problem>[];
  final List<String> costs = factor.table?.cost ?? const <String>[];
  final List<Pack> packs = <Pack>[];
  int unordered = 0;
  for (final RowClass? rowClass in <RowClass?>{
    for (final FactorValue value in values) value.tableClass,
  }) {
    final List<FactorValue> group = <FactorValue>[
      for (final FactorValue value in values)
        if (value.tableClass == rowClass) value,
    ];
    packs.addAll(_fill(factor, group, costs, limits, problems));
    // A pack is one row, so it is one class: the count without the table's
    // order fills each class group on its own.
    unordered += _withoutOrder(group, costs, limits);
  }
  return Packed(packs, problems, unordered);
}

/// Fills [group] in table order into packs, adding a `pack-over-limit` problem
/// for every value no single machine can carry.
List<Pack> _fill(
  Factor factor,
  List<FactorValue> group,
  List<String> costs,
  Map<String, int> limits,
  List<Problem> problems,
) {
  final List<FactorValue> table = factor.values;
  for (final FactorValue value in group) {
    for (final String cost in costs) {
      final int? limit = limits[cost];
      final int given = value.costs[cost] ?? 0;
      if (limit != null && given > limit) {
        problems.add(Problem('pack-over-limit',
            'values.${value.name}: one machine cannot walk it, $given of $cost passes the limit $limit'));
      }
    }
  }
  List<Pack> packs = <Pack>[];
  List<FactorValue> open = <FactorValue>[];
  Map<String, int> sums = <String, int>{};
  for (final FactorValue value in group) {
    Map<String, int> next = <String, int>{
      for (final String cost in costs)
        cost: (sums[cost] ?? 0) + (value.costs[cost] ?? 0),
    };
    bool over(Map<String, int> sumsOf) => sumsOf.entries
        .any((MapEntry<String, int> entry) => entry.value > limits[entry.key]!);
    if (open.isNotEmpty && over(next)) {
      packs = <Pack>[
        ...packs,
        Pack(factor.name, List<FactorValue>.unmodifiable(open),
            packName(table, open), sums, costs, limits),
      ];
      // The value that closed one pack opens the next, so its own sums start
      // from nothing rather than from the pack that just ended.
      open = <FactorValue>[];
      next = <String, int>{
        for (final String cost in costs) cost: value.costs[cost] ?? 0,
      };
    }
    open.add(value);
    sums = next;
  }
  if (open.isNotEmpty) {
    packs = <Pack>[
      ...packs,
      Pack(factor.name, List<FactorValue>.unmodifiable(open),
          packName(table, open), sums, costs, limits),
    ];
  }
  return packs;
}

/// The packs [values] fall into when a pack may take them in any order: the
/// largest share of a limit first, into the first pack it still fits.
int _withoutOrder(
  List<FactorValue> values,
  List<String> costs,
  Map<String, int> limits,
) {
  double share(FactorValue value) {
    double best = 0;
    for (final String cost in costs) {
      final int? limit = limits[cost];
      if (limit != null && limit > 0) {
        best = math.max(best, (value.costs[cost] ?? 0) / limit);
      }
    }
    return best;
  }

  final List<FactorValue> left = values.toList()
    ..sort((FactorValue a, FactorValue b) => share(b).compareTo(share(a)));
  final List<Map<String, int>> bins = <Map<String, int>>[];
  for (final FactorValue value in left) {
    int place = -1;
    for (int i = 0; i < bins.length; i++) {
      if (costs.every((String cost) =>
          (bins[i][cost] ?? 0) + (value.costs[cost] ?? 0) <= limits[cost]!)) {
        place = i;
        break;
      }
    }
    if (place < 0) {
      bins.add(<String, int>{});
      place = bins.length - 1;
    }
    for (final String cost in costs) {
      bins[place][cost] = (bins[place][cost] ?? 0) + (value.costs[cost] ?? 0);
    }
  }
  return bins.length;
}

/// The name of [values]: the labels of the runs of table-adjacent values, a run
/// of three or more as `A to B`, shorter runs listed, joined by `, `.
///
/// Adjacency is in the table, so a pack that skips a line of another class or
/// runner never claims that line in a range.
String packName(List<FactorValue> table, List<FactorValue> values) {
  final List<int> at = <int>[
    for (final FactorValue value in values) table.indexOf(value)
  ];
  final List<List<FactorValue>> runs = <List<FactorValue>>[];
  int start = 0;
  for (int i = 1; i <= values.length; i++) {
    if (i == values.length || at[i] != at[i - 1] + 1) {
      runs.add(values.sublist(start, i));
      start = i;
    }
  }
  return runs
      .map((List<FactorValue> run) => run.length >= 3
          ? '${run.first.label} to ${run.last.label}'
          : run.map((FactorValue value) => value.label).join(', '))
      .join(', ');
}
