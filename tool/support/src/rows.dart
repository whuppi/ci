/// Derives the CI matrix rows from the model's row specs.
library;

import 'space.dart';
import 'types.dart';

/// The rows derived from a model, and what is wrong with the specs.
class Derived {
  /// Creates a result.
  const Derived(this.rows, this.problems);

  /// The rows without a problem, in file order.
  final List<RunRow> rows;

  /// What is wrong with the specs and the checks.
  final List<Problem> problems;
}

/// Derives each spec's class, name, arguments and capability keys.
///
/// A spec with a problem yields no row. A check that has a world, is not
/// local and has no row is a `check-not-run` problem.
Derived deriveRows(Model model) {
  final List<RunRow> rows = <RunRow>[];
  final List<Problem> problems = <Problem>[];
  final Set<String> placed = <String>{};
  final Set<String> keys = <String>{};
  final Set<String> names = <String>{};

  for (final RowSpec spec in model.rows) {
    final String who = 'row ${spec.cell} on ${spec.runner}';
    final Runner? runner = model.runners[spec.runner];
    if (runner == null) {
      problems.add(Problem('unknown-runner', '$who: the runner is not in runners'));
      continue;
    }
    final (Cell?, String) found = _find(model, spec.cell);
    final Cell? cell = found.$1;
    if (cell == null) {
      problems.add(Problem('no-such-cell', '$who: ${found.$2}'));
      continue;
    }
    final World world = cell.world;
    String? mismatch;
    for (final Factor factor in world.factors) {
      if (factor.from == FactorSource.runner &&
          runner.at[factor.name] != cell.value(factor.name)) {
        mismatch = '$who: the runner has ${factor.name}='
            '${runner.at[factor.name]}, the cell has ${cell.value(factor.name)}';
      }
    }
    if (mismatch != null) {
      problems.add(Problem('runner-mismatch', mismatch));
      continue;
    }
    if (!placed.add('${spec.cell}|${spec.runner}')) {
      problems.add(Problem('duplicate-row', '$who: the row is listed twice'));
      continue;
    }

    final Check check = model.checks[cell.value(world.checkFactor.name)]!;
    final List<Factor> chosen = <Factor>[
      for (final Factor factor in world.factors)
        if (factor.from == FactorSource.free) factor,
    ];
    final String key = <String>[
      world.name,
      check.name,
      for (final Factor factor in chosen) cell.value(factor.name),
    ].join('\u0000');
    final List<Factor> away = <Factor>[
      for (final Factor factor in chosen)
        if (cell.value(factor.name) != factor.values.first.name) factor,
    ];
    final RowClass rowClass = !keys.add(key)
        ? RowClass.portability
        : (away.length <= 1 ? RowClass.base : RowClass.pairWise);

    final List<String> parts = <String>[
      if (check.label.isNotEmpty) check.label,
      for (final Factor factor in away)
        factor.valueNamed(cell.value(factor.name)).label,
    ];
    final String title = parts.isEmpty
        ? ''
        : parts.first +
            (parts.length > 1 ? ' ${parts.skip(1).join(', ')}' : '');
    final String mark = switch (rowClass) {
      RowClass.base => '',
      RowClass.portability => ' [P]',
      RowClass.pairWise => ' [pairs]',
    };
    final String name = '${check.kind}: $title (${runner.label})$mark';
    if (!names.add(name)) {
      problems.add(Problem('duplicate-row-name', '$who: the name "$name" is taken'));
    }

    final List<String> args = <String>[
      for (final Factor factor in away)
        if (factor.arg != null) '${factor.arg}=${cell.value(factor.name)}',
    ];
    final Map<String, String> capabilities =
        Map<String, String>.of(check.capabilities);
    for (final Factor factor in world.factors) {
      if (factor.from == FactorSource.check) {
        continue;
      }
      final Map<String, String> more =
          factor.valueNamed(cell.value(factor.name)).capabilities;
      for (final MapEntry<String, String> entry in more.entries) {
        final String? had = capabilities[entry.key];
        if (had != null && had != entry.value) {
          problems.add(Problem('capability-conflict',
              '$who: ${entry.key} is "$had" and "${entry.value}"'));
        } else {
          capabilities[entry.key] = entry.value;
        }
      }
    }
    rows.add(RunRow(name, rowClass, spec.runner, check.name, args, capabilities,
        spec.timeout, spec.cell));
  }

  final Set<String> run = <String>{for (final RunRow row in rows) row.check};
  for (final Check check in model.checks.values) {
    if (check.world != null && !check.isLocal && !run.contains(check.name)) {
      problems.add(Problem('check-not-run', '${check.name} has no row'));
    }
  }
  return Derived(rows, problems);
}

/// The existing cell with the id [id], or the reason there is none.
(Cell?, String) _find(Model model, String id) {
  final int slash = id.indexOf('/');
  World? world;
  if (slash > 0) {
    for (final World candidate in model.worlds) {
      if (candidate.name == id.substring(0, slash)) {
        world = candidate;
      }
    }
  }
  if (world == null) {
    return (null, 'the cell is in no world');
  }
  for (final Cell candidate in combinations(world)) {
    if (candidate.id != id) {
      continue;
    }
    for (final Never never in world.never) {
      if (never.at.holds(candidate)) {
        return (null, 'the cell cannot exist: ${never.why}');
      }
    }
    return (candidate, '');
  }
  return (null, 'the id is no combination of ${world.name}');
}

/// Puts the rows of [world] on their cells.
Placement placeRuns(World world, List<RunRow> rows) {
  final Map<String, List<String>> byCell = <String, List<String>>{};
  for (final RunRow row in rows) {
    if (row.cell.startsWith('${world.name}/')) {
      byCell.putIfAbsent(row.cell, () => <String>[]).add(row.name);
    }
  }
  return Placement(byCell, const <Problem>[]);
}
