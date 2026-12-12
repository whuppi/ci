/// Derives the CI rows from the model's row specs.
library;

import 'calls.dart';
import 'lock.dart';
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

/// The text a row key has when a row asks for it as [had] and as [value], or
/// null when they conflict: equal texts are one, and `true` gives way to a
/// specific text, the build of what `true` asks for. [had] is null when the
/// key is not set yet.
String? refineCapability(String? had, String value) {
  if (had == null || had == value || (had == 'true' && value != 'false')) {
    return value;
  }
  if (value == 'true' && had != 'false') {
    return had;
  }
  return null;
}

/// Derives each spec's class, name, arguments and capability keys.
///
/// A spec with a problem yields no row. A spec whose cell ends in `*` is one
/// row per value of the table factor it ends at, each classed by the table's
/// class column and left out when the table names another row's runner.
/// A check that has a world, is not local and has no row is a
/// `check-not-run` problem. A template needing a number the range [lock]
/// lacks is a `no-number` problem. A row on a runner newer than its range's
/// newest version is `ahead`.
Derived deriveRows(Model model, [Lock? lock]) {
  final List<RunRow> rows = <RunRow>[];
  final List<Problem> problems = <Problem>[];
  final Set<String> placed = <String>{};
  final Set<String> keys = <String>{};
  final Set<String> names = <String>{};

  for (int i = 0; i < model.rows.length; i++) {
    for (final RowSpec spec in _expandSpec(model, model.rows[i], problems)) {
      final String who = 'row ${spec.cell} on ${spec.runner}';
      final Runner? runner = model.runners[spec.runner];
      if (runner == null) {
        problems.add(
            Problem('unknown-runner', '$who: the runner is not in runners'));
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
        problems.add(
            Problem('duplicate-row', '$who: the row is listed twice'));
        continue;
      }

      final Check check = model.checks[cell.value(world.checkFactor.name)]!;

      Problem? missing;
      String? fill(Factor factor, String text) {
        final String? rangeName = rangeNameFor(factor, cell.value);
        final String? filled = fillForRange(model, lock, rangeName, text);
        if (filled == null) {
          missing = noNumber(model, lock, rangeName, text, who);
        }
        return filled;
      }

      final List<Factor> chosen = <Factor>[
        for (final Factor factor in world.factors)
          if (factor.from == FactorSource.free) factor,
      ];
      final List<Factor> away = <Factor>[
        for (final Factor factor in chosen)
          if (cell.value(factor.name) != factor.values.first.name) factor,
      ];
      final List<Factor> named = <Factor>[
        for (final Factor factor in chosen)
          if (factor.namesValues || away.contains(factor)) factor,
      ];
      final List<String> labels = <String>[
        if (check.label.isNotEmpty) check.label,
        for (final Factor factor in named)
          fill(factor, factor.valueNamed(cell.value(factor.name)).label) ?? '',
      ];
      final Map<String, String> capabilities =
          Map<String, String>.of(check.capabilities);
      final List<Problem> conflicts = <Problem>[];
      for (final Factor factor in world.factors) {
        if (factor.from == FactorSource.check) {
          continue;
        }
        final Map<String, String> more = factor
            .valueNamed(cell.value(factor.name))
            .capabilitiesFor(cell.value);
        for (final MapEntry<String, String> entry in more.entries) {
          final String value = fill(factor, entry.value) ?? '';
          final String? had = capabilities[entry.key];
          final String? refined = refineCapability(had, value);
          if (refined == null) {
            conflicts.add(Problem('capability-conflict',
                '$who: ${entry.key} is "$had" and "$value"'));
          } else {
            capabilities[entry.key] = refined;
          }
        }
      }
      final Problem? gap = missing;
      if (gap != null) {
        problems.add(gap);
        continue;
      }
      problems.addAll(conflicts);

      bool ahead = false;
      for (final MapEntry<String, String> entry in runner.versions.entries) {
        final String? newest = lock?.ranges[entry.key]?.newest;
        if (newest != null && compareVersions(entry.value, newest) > 0) {
          ahead = true;
        }
      }
      final String key = <String>[
        world.name,
        check.name,
        for (final Factor factor in chosen) cell.value(factor.name),
      ].join('\u0000');
      // A factor may name several base choices (`bases`): a row on one of
      // them is not away from base in that factor, so a floor of the second
      // browser is one step from a base.
      final int counted = chosen
          .where((Factor factor) => !factor.isBase(cell.value(factor.name)))
          .length;
      final RowClass computed = ahead
          ? RowClass.ahead
          : (!keys.add(key)
              ? RowClass.portability
              : (counted <= 1 ? RowClass.base : RowClass.pairWise));
      // A row may state its class to place it in a rarer run than it computes
      // to: a check that walks one part of a table belongs to a pair-wise run
      // whatever number of factors its cell is away on. A stated class never
      // places a row in a commoner run than the computed one. A row entry
      // never names the class it already has; a class column of a table does,
      // because the table lists one class per line and writes it even when
      // the row computes to it.
      RowClass rowClass = computed;
      // The table classes each of its lines, and that class places every row
      // on the value, whether the cell ended in `*` or named it. An entry's
      // own `class` serves the rows the table leaves free.
      RowClass? stated = spec.stated;
      bool fromTable = spec.statedFromTable;
      for (final Factor factor in world.factors) {
        if (factor.table == null) {
          continue;
        }
        final RowClass? line =
            factor.valueNamed(cell.value(factor.name)).tableClass;
        if (line != null) {
          stated = line;
          fromTable = true;
          break;
        }
      }
      if (stated != null) {
        if (stated == computed && !fromTable) {
          problems.add(Problem('bad-row-class',
              '$who: rows[$i].class: "${rowClassName(computed)}" is the class the row computes to; take the key out'));
          continue;
        }
        if (rowClassRarity(stated) < rowClassRarity(computed)) {
          problems.add(Problem('bad-row-class', fromTable
              ? '$who: the table class "${rowClassName(stated)}" runs the row in every run "${rowClassName(computed)}" runs in and more; a class column is for a rarer run only'
              : '$who: rows[$i].class: "${rowClassName(stated)}" runs the row in every run "${rowClassName(computed)}" runs in and more; a stated class is for a rarer run only'));
          continue;
        }
        rowClass = stated;
      }

      final String title = labels.isEmpty
          ? ''
          : labels.first +
              (labels.length > 1 ? ' ${labels.skip(1).join(', ')}' : '');
      final String mark =
          rowClass == RowClass.base ? '' : ' [${rowClassName(rowClass)}]';
      final String name = '${check.kind}: $title (${runner.label})$mark';
      if (!names.add(name)) {
        problems.add(
            Problem('duplicate-row-name', '$who: the name "$name" is taken'));
      }

      final List<String> args = <String>[
        for (final Factor factor in away)
          if (factor.arg != null) '${factor.arg}=${cell.value(factor.name)}',
      ];
      rows.add(RunRow(name, rowClass, spec.runner, check.name, args,
          capabilities, spec.timeout ?? check.timeout, spec.cell));
    }
  }

  final Set<String> run = <String>{for (final RunRow row in rows) row.check};
  for (final Check check in model.checks.values) {
    if (check.world != null && !check.isLocal && !run.contains(check.name)) {
      problems.add(Problem('check-not-run', '${check.name} has no row'));
    }
  }
  return Derived(rows, problems);
}

/// The row specs [spec] stands for: itself, unless its cell ends in `*`,
/// which is one row per value of the table factor it ends at. Each line's
/// class column states that row's class; a column of `runner` limits the
/// value to one runner key.
List<RowSpec> _expandSpec(Model model, RowSpec spec, List<Problem> problems) {
  if (!spec.cell.endsWith('/*')) {
    return <RowSpec>[spec];
  }
  final String who = 'row ${spec.cell} on ${spec.runner}';
  final int slash = spec.cell.indexOf('/');
  World? world;
  if (slash > 0) {
    for (final World candidate in model.worlds) {
      if (candidate.name == spec.cell.substring(0, slash)) {
        world = candidate;
      }
    }
  }
  if (world == null || world.factors.last.table == null) {
    problems.add(Problem('no-such-cell',
        '$who: "*" stands for the world\'s last factor, which reads no table'));
    return const <RowSpec>[];
  }
  final Factor table = world.factors.last;
  final String head = spec.cell.substring(0, spec.cell.length - 1);
  // A runner key the model does not know cannot filter lines: the row itself
  // is the unknown-runner problem.
  final bool filter = model.runners.containsKey(spec.runner);
  return <RowSpec>[
    for (final FactorValue value in table.values)
      if (!filter || value.tableRunner == null || value.tableRunner == spec.runner)
        RowSpec(
          '$head${value.name}',
          spec.runner,
          spec.timeout,
          value.tableClass ?? spec.stated,
          value.tableClass != null,
        ),
  ];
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
