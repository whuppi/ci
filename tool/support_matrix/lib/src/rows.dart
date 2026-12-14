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

/// One row a `*` spec stands for: the spec, and, for a walk, the ids of every
/// cell the row sits on, the title the walk's label gives it, and the one
/// argument word that hands the walk's values to the check.
class _Plan {
  const _Plan(this.spec)
      : cells = null,
        title = null,
        argWord = null,
        walkSeconds = null;

  /// A walk plan: one row over [cells], titled [title], passing [argWord],
  /// whose values may take [walkSeconds] each.
  const _Plan.walk(
      this.spec, this.cells, this.title, this.argWord, this.walkSeconds);

  /// The seconds each value of the walk may take; null when the walk names no
  /// limits.
  final int? walkSeconds;

  /// The row's spec.
  final RowSpec spec;

  /// The cells the walk row sits on, in table order; null for one cell.
  final List<String>? cells;

  /// The walk's row title; null when the labels come from the cell.
  final String? title;

  /// `ARG=value,value,…` for the walk; null when the row passes none.
  final String? argWord;
}

/// Derives each spec's class, name, arguments and capability keys.
///
/// A spec with a problem yields no row, except a row over its runner's ceiling,
/// which keeps its row so its check still has one. A spec whose cell ends in `*` is one
/// row per value of the table factor it ends at, each classed by the table's
/// class column and left out when the table names another row's runner. On a
/// table that walks, it is instead one row per walk: the row sits on every
/// cell of its walk, takes its title from the walk's label, and hands the
/// walk's values to the check through the factor's own argument, joined by
/// commas.
///
/// A `*` row over a table factor on a scarce runner that neither walks nor
/// states `each` is a `scarce-unwalked` problem, and walking on a runner the
/// model does not mark scarce without a `walk_why` is `walk-not-scarce`.
/// A check that has a world, is not local and has no row is a
/// `check-not-run` problem. A template needing a number the range [lock]
/// lacks is a `no-number` problem. A row on a runner newer than its range's
/// newest version is `ahead`. A check with `inner_limit` on a runner that
/// states no `slow` is a `no-slow` problem, and its row runs at a slow of 1.
Derived deriveRows(Model model, [Lock? lock]) {
  final List<RunRow> rows = <RunRow>[];
  final List<Problem> problems = <Problem>[];
  final Set<String> placed = <String>{};
  final Set<String> keys = <String>{};
  final Set<String> names = <String>{};

  for (int i = 0; i < model.rows.length; i++) {
    for (final _Plan plan in _expandSpec(model, model.rows[i], problems)) {
      final RowSpec spec = plan.spec;
      final String who = 'row ${spec.cell} on ${spec.runner}';
      final Runner? runner = model.runners[spec.runner];
      if (runner == null) {
        problems.add(
            Problem('unknown-runner', '$who: the runner is not in runners'));
        continue;
      }
      final List<String> cellIds = plan.cells ?? <String>[spec.cell];
      final List<Cell> cellsFound = <Cell>[];
      String? missingCell;
      for (final String id in cellIds) {
        final (Cell?, String) found = _find(model, id);
        if (found.$1 == null) {
          missingCell = '$who: ${found.$2}';
          break;
        }
        cellsFound.add(found.$1!);
      }
      if (missingCell != null) {
        problems.add(Problem('no-such-cell', missingCell));
        continue;
      }
      final Cell cell = cellsFound.first;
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
      String? taken;
      for (final String id in cellIds) {
        if (!placed.add('$id|${spec.runner}')) {
          taken = '$who: the row is listed twice';
        }
      }
      if (taken != null) {
        problems.add(Problem('duplicate-row', taken));
        continue;
      }

      final Check check = model.checks[cell.value(world.checkFactor.name)]!;

      Problem? missing;
      String? fill(Factor factor, Cell atCell, String text) {
        final String? rangeName = rangeNameFor(factor, atCell.value);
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
          fill(factor, cell, factor.valueNamed(cell.value(factor.name)).label) ??
              '',
      ];
      final Map<String, String> capabilities =
          Map<String, String>.of(check.capabilities);
      final List<Problem> conflicts = <Problem>[];
      for (final Cell atCell in cellsFound) {
        for (final Factor factor in world.factors) {
          if (factor.from == FactorSource.check) {
            continue;
          }
          final Map<String, String> more = factor
              .valueNamed(atCell.value(factor.name))
              .capabilitiesFor(atCell.value);
          for (final MapEntry<String, String> entry in more.entries) {
            final String value = fill(factor, atCell, entry.value) ?? '';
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
      // browser is one step from a base. A walk row is classed on its first
      // cell; the table loader refuses a walk whose lines carry different
      // classes (`walk-mixed-class`), so one class stands for the walk.
      final int counted = chosen
          .where((Factor factor) => !factor.isBase(cell.value(factor.name)))
          .length;
      final RowClass computed = ahead
          ? RowClass.ahead
          : (!keys.add(key)
              ? RowClass.portability
              : (counted <= 1 ? RowClass.base : RowClass.pairWise));
      // A row may state its class to place it in a rarer run than it computes
      // to: a check that runs one walk of a table belongs to a pair-wise run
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

      final String title = plan.title ??
          (labels.isEmpty
              ? ''
              : labels.first +
                  (labels.length > 1 ? ' ${labels.skip(1).join(', ')}' : ''));
      final String mark =
          rowClass == RowClass.base ? '' : ' [${rowClassName(rowClass)}]';
      final String name = '${check.kind}: $title (${runner.label})$mark';
      if (!names.add(name)) {
        problems.add(
            Problem('duplicate-row-name', '$who: the name "$name" is taken'));
      }

      final List<String> args = plan.argWord != null
          ? <String>[plan.argWord!]
          : <String>[
              for (final Factor factor in away)
                if (factor.arg != null) '${factor.arg}=${cell.value(factor.name)}',
            ];
      if (check.innerLimit != null && runner.slow == null) {
        problems.add(Problem('no-slow',
            '$who: the check states inner_limit and the runner ${spec.runner} states no slow'));
      }
      final int slow = _rowSlow(cell, runner);
      if (check.innerLimit != null) {
        args.add('SLOW=$slow');
      }
      final int timeout = _rowTimeout(spec, check, plan, slow);
      final int ceiling = runner.ceiling ?? _hostedCeiling;
      if (timeout > ceiling) {
        problems.add(Problem('timeout-over-ceiling',
            '$who: the job takes $timeout minutes, over the runner\'s $ceiling; split the walk'));
      }
      rows.add(RunRow(name, rowClass, spec.runner, check.name, args,
          capabilities, timeout, cellIds, plan.cells != null,
          hung: check.hung));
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

/// The longest job a hosted runner takes, in minutes.
const int _hostedCeiling = 360;

/// A row's job timeout in minutes: its healthy timeout plus one full expiry of
/// its check's inner bound, scaled by the row's [slow] factor and rounded up
/// to the minute. A check with no inner bound has the healthy timeout alone.
int _rowTimeout(RowSpec spec, Check check, _Plan plan, int slow) {
  final int healthy = _healthyTimeout(spec, check, plan);
  final int? inner = check.innerLimit;
  if (inner == null) {
    return healthy;
  }
  return healthy + (inner * slow + 59) ~/ 60;
}

/// The factor a row's bounds are multiplied by: its runner's `slow` times the
/// `slow` of every factor value on its cell that states one, a missing one
/// counting 1. A walk row's cells differ only in the walked value, which comes
/// from a table and carries no `slow`, so the first cell stands for all.
int _rowSlow(Cell cell, Runner runner) {
  int slow = runner.slow ?? 1;
  for (final Factor factor in cell.world.factors) {
    slow *= factor.valueNamed(cell.value(factor.name)).slow ?? 1;
  }
  return slow;
}

/// A row's healthy job timeout in minutes: its own when it states one, else
/// its check's. A walk row takes its check's minutes outside the walk plus,
/// for each of its values, the seconds that value may take, rounded up to the
/// minute once for the whole walk.
int _healthyTimeout(RowSpec spec, Check check, _Plan plan) {
  if (spec.timeout != null) {
    return spec.timeout!;
  }
  final int? seconds = plan.walkSeconds;
  if (plan.cells == null || seconds == null) {
    return check.timeout;
  }
  return check.timeout + (plan.cells!.length * seconds + 59) ~/ 60;
}

/// The row plans [spec] stands for: itself, unless its cell ends in `*`,
/// which is one row per value of the table factor it ends at — or, on a
/// table that walks, one row per walk, sitting on every cell of the walk in
/// the table's order. Each line's class column states that row's class; a
/// column of `runner` limits the value to one runner key. A `*` row over a
/// table factor on a scarce runner that says neither `walks` nor `each`, and
/// walking on a runner that is not scarce without a `walk_why`, are problems.
List<_Plan> _expandSpec(Model model, RowSpec spec, List<Problem> problems) {
  if (!spec.cell.endsWith('/*')) {
    return <_Plan>[_Plan(spec)];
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
    return const <_Plan>[];
  }
  final Factor table = world.factors.last;
  final TableSource source = table.table!;
  final Runner? runner = model.runners[spec.runner];
  if (runner != null) {
    if (runner.scarce != null && source.walks == null && source.each == null) {
      problems.add(Problem('scarce-unwalked',
          '$who: the runner is scarce (${runner.scarce}); a "*" row over a table on a scarce runner says walks or each'));
    }
    if (runner.scarce == null &&
        source.walks != null &&
        source.walkWhy == null) {
      problems.add(Problem('walk-not-scarce',
          '$who: the factor walks on ${spec.runner}, which is not scarce; state the reason as walk_why, or give the values rows of their own'));
    }
  }
  final String head = spec.cell.substring(0, spec.cell.length - 1);
  // A runner key the model does not know cannot filter lines: the row itself
  // is the unknown-runner problem.
  final bool filter = model.runners.containsKey(spec.runner);
  final List<FactorValue> lines = <FactorValue>[
    for (final FactorValue value in table.values)
      if (!filter ||
          value.tableRunner == null ||
          value.tableRunner == spec.runner)
        value,
  ];
  if (source.walks == null) {
    return <_Plan>[
      for (final FactorValue value in lines)
        _Plan(RowSpec(
          '$head${value.name}',
          spec.runner,
          spec.timeout,
          value.tableClass ?? spec.stated,
          value.tableClass != null,
        )),
    ];
  }
  // One row per distinct value of the walk column, in table order, within the
  // row's runner and class: the table loader has refused a walk whose lines
  // carry different classes (`walk-mixed-class`), so the class part of the
  // key only separates a table class from the entry's stated one. Lines of
  // one walk that the runner filter drops leave the walk as the rest of the
  // table sees it.
  final List<String> order = <String>[];
  final Map<String, List<FactorValue>> groups = <String, List<FactorValue>>{};
  for (final FactorValue value in lines) {
    final String walk = value.tableWalk!;
    final String classWord = value.tableClass == null
        ? (spec.stated == null ? '-' : rowClassName(spec.stated!))
        : rowClassName(value.tableClass!);
    final String group = '$walk\u0000$classWord';
    if (!groups.containsKey(group)) {
      order.add(group);
      groups[group] = <FactorValue>[];
    }
    groups[group]!.add(value);
  }
  final List<_Plan> plans = <_Plan>[];
  for (final String group in order) {
    final List<FactorValue> members = groups[group]!;
    final String walk = members.first.tableWalk!;
    final RowClass? stated = members.first.tableClass ?? spec.stated;
    plans.add(_Plan.walk(
      RowSpec(
        '$head${members.first.name}',
        spec.runner,
        spec.timeout,
        stated,
        members.first.tableClass != null,
      ),
      <String>[for (final FactorValue v in members) '$head${v.name}'],
      source.walkLabel!.replaceAll('{${source.walks}}', walk),
      '${table.arg}=${members.map((FactorValue v) => v.name).join(',')}',
      source.walkSeconds,
    ));
  }
  return plans;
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

/// Puts the rows of [world] on their cells. A walk row sits on every cell of
/// its walk.
Placement placeRuns(World world, List<RunRow> rows) {
  final Map<String, List<String>> byCell = <String, List<String>>{};
  final String start = '${world.name}/';
  for (final RunRow row in rows) {
    for (final String id in row.cells) {
      if (id.startsWith(start)) {
        byCell.putIfAbsent(id, () => <String>[]).add(row.name);
      }
    }
  }
  return Placement(byCell, const <Problem>[]);
}
