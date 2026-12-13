/// Derives the CI rows from the model's row specs.
library;

import 'calls.dart';
import 'lock.dart';
import 'pack.dart';
import 'space.dart';
import 'types.dart';

/// The text a row key has when a row asks for it as [had] and as [value], or
/// null when they conflict: equal texts are one, and `true` gives way to a
/// specific text, the build of what `true` asks for.
String? refineCapability(String? had, String value) {
  if (had == null || had == value || (had == 'true' && value != 'false')) {
    return value;
  }
  if (value == 'true' && had != 'false') {
    return had;
  }
  return null;
}

/// Where a row spec came from and what it packs, for the report of machines.
class Machine {
  /// Creates a record.
  const Machine(
    this.world,
    this.factor,
    this.runner,
    this.packs,
    this.withoutOrder,
  );

  /// The world the packed factor sits in.
  final String world;

  /// The packed factor's name.
  final String factor;

  /// The runner key the pack was filled for.
  final String runner;

  /// The machines the pack comes to, keeping the table's order.
  final int packs;

  /// The machines the same values fall into when a pack may take them in any
  /// order: the price of names that read as ranges.
  final int withoutOrder;

  /// The line `check` prints for this factor.
  String get line => '$world.$factor on $runner: $packs machines '
      '($withoutOrder without order)';
}

/// The rows derived from a model, and what is wrong with the specs.
class Derived {
  /// Creates a result.
  const Derived(this.rows, this.problems, [this.machines = const <Machine>[]]);

  /// The rows without a problem, in file order.
  final List<RunRow> rows;

  /// What is wrong with the specs and the checks.
  final List<Problem> problems;

  /// One record per packed factor and runner that filled rows.
  final List<Machine> machines;
}

/// The jobs each row class puts on one runner the model calls scarce.
class ScarceJobs {
  /// Creates a count.
  const ScarceJobs(this.runner, this.reason, this.byClass);

  /// The runner key.
  final String runner;

  /// Why the runner is scarce, as the model states it.
  final String reason;

  /// Row class to the jobs of that class on the runner.
  final Map<RowClass, int> byClass;

  /// The line `check` prints for this runner.
  String get line => 'scarce $runner: '
      '${[for (final RowClass rowClass in RowClass.values) '${rowClassName(rowClass)} ${byClass[rowClass] ?? 0}'].join(', ')} jobs';
}

/// The jobs each class puts on each scarce runner of [model], given [rows].
List<ScarceJobs> scarceJobs(Model model, List<RunRow> rows) {
  final List<ScarceJobs> out = <ScarceJobs>[];
  for (final MapEntry<String, Runner> entry in model.runners.entries) {
    final String? scarce = entry.value.scarce;
    if (scarce == null) {
      continue;
    }
    final Map<RowClass, int> byClass = <RowClass, int>{};
    for (final RunRow row in rows) {
      if (row.runner == entry.key) {
        byClass[row.rowClass] = (byClass[row.rowClass] ?? 0) + 1;
      }
    }
    out.add(ScarceJobs(entry.key, scarce, byClass));
  }
  return out;
}

/// Derives each spec's class, name, arguments and capability keys.
///
/// A spec with a problem yields no row. A spec whose cell ends in `*` is one
/// row per value of the table factor it ends at, each classed by the table's
/// class column and left out when the table names another row's runner; when
/// that factor packs, it is one row per pack of values instead, named by the
/// pack and carrying the pack in the factor's own `make` argument. A check that
/// has a world, is not local and has no row is a `check-not-run` problem. A
/// template needing a number the range [lock] lacks is a `no-number` problem. A
/// row on a runner newer than its range's newest version is `ahead`.
Derived deriveRows(Model model, [Lock? lock]) {
  final List<RunRow> rows = <RunRow>[];
  final List<Problem> problems = <Problem>[];
  final List<Machine> machines = <Machine>[];
  final Set<String> placed = <String>{};
  final Set<String> keys = <String>{};
  final Set<String> names = <String>{};

  for (int i = 0; i < model.rows.length; i++) {
    for (final RowSpec spec
        in _expandSpec(model, model.rows[i], problems, machines)) {
      final String who = 'row ${spec.where} on ${spec.runner}';
      final Runner? runner = model.runners[spec.runner];
      if (runner == null) {
        problems.add(
            Problem('unknown-runner', '$who: the runner is not in runners'));
        continue;
      }
      final List<Cell> cells = <Cell>[];
      String? missingCell;
      for (final String id in spec.cells) {
        final (Cell?, String) found = _find(model, id);
        if (found.$1 == null) {
          missingCell = '$who: ${found.$2}';
          break;
        }
        cells.add(found.$1!);
      }
      if (missingCell != null) {
        problems.add(Problem('no-such-cell', missingCell));
        continue;
      }
      final Cell cell = cells.first;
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
      final String place = '${spec.cells.join('|')}|${spec.runner}';
      if (!placed.add(place)) {
        problems.add(
            Problem('duplicate-row', '$who: the row is listed twice'));
        continue;
      }

      final Check check = model.checks[cell.value(world.checkFactor.name)]!;

      Problem? gap;
      String? fill(Factor factor, String text) {
        final String? rangeName = rangeNameFor(factor, cell.value);
        final String? filled = fillForRange(model, lock, rangeName, text);
        if (filled == null) {
          gap = noNumber(model, lock, rangeName, text, who);
        }
        return filled;
      }

      final List<Factor> chosen = <Factor>[
        for (final Factor factor in world.factors)
          if (factor.from == FactorSource.free) factor,
      ];
      final List<Factor> packed = <Factor>[
        for (final Factor factor in chosen)
          if (spec.pack != null && factor.name == spec.pack!.factor) factor,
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
          factor == packed.firstOrNull
              ? spec.pack!.name
              : fill(factor,
                      factor.valueNamed(cell.value(factor.name)).label) ??
                  '',
      ];
      final Map<String, String> capabilities =
          Map<String, String>.of(check.capabilities);
      final List<Problem> conflicts = <Problem>[];
      for (final Cell every in cells) {
        for (final Factor factor in world.factors) {
          if (factor.from == FactorSource.check) {
            continue;
          }
          final Map<String, String> more = factor
              .valueNamed(every.value(factor.name))
              .capabilitiesFor(every.value);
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
      }
      final Problem? missed = gap;
      if (missed != null) {
        problems.add(missed);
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
        for (final Factor factor in chosen)
          factor == packed.firstOrNull ? spec.where : cell.value(factor.name),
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
      // to: a check that walks a pack of a table belongs to a pair-wise run
      // whatever number of factors its cells are away on. A stated class never
      // places a row in a commoner run than the computed one. A row entry
      // never names the class it already has; a class column of a table does,
      // because the table lists one class per line and writes it even when
      // the row computes to it.
      RowClass rowClass = computed;
      RowClass? stated = spec.stated;
      bool fromTable = spec.statedFromTable;
      for (final Factor factor in world.factors) {
        if (factor.table == null || packed.contains(factor)) {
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
          if (factor.arg != null && !packed.contains(factor))
            '${factor.arg}=${cell.value(factor.name)}',
      ];
      final Pack? pack = spec.pack;
      if (pack != null) {
        final Factor factor = packed.first;
        args.add('${factor.arg}=${pack.argumentText}');
        final int? disk = pack.limits[diskCost];
        if (disk != null) {
          args.add('$capacityArgument=$disk');
        }
      }
      rows.add(RunRow(name, rowClass, spec.runner, check.name, args,
          capabilities, spec.timeout ?? check.timeout, spec.cells, pack));
    }
  }

  final Set<String> run = <String>{for (final RunRow row in rows) row.check};
  for (final Check check in model.checks.values) {
    if (check.world != null && !check.isLocal && !run.contains(check.name)) {
      problems.add(Problem('check-not-run', '${check.name} has no row'));
    }
  }
  return Derived(rows, problems, machines);
}

/// The row specs [spec] stands for: itself, unless its cell ends in `*`,
/// which is one row per value of the table factor it ends at — or one row per
/// pack of them, when that factor packs. Each line's class column states that
/// row's class; a column of `runner` limits the value to one runner key.
List<RowSpec> _expandSpec(
  Model model,
  RowSpec spec,
  List<Problem> problems,
  List<Machine> machines,
) {
  final String head = spec.cells.first;
  if (!head.endsWith('/*')) {
    return <RowSpec>[spec];
  }
  final String who = 'row $head on ${spec.runner}';
  final int slash = head.indexOf('/');
  World? world;
  if (slash > 0) {
    for (final World candidate in model.worlds) {
      if (candidate.name == head.substring(0, slash)) {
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
  final Runner? runner = model.runners[spec.runner];
  final String stem = head.substring(0, head.length - 1);
  // A runner key the model does not know cannot filter lines or bounds: the
  // row itself is the unknown-runner problem.
  if (runner == null) {
    return <RowSpec>[
      for (final FactorValue value in table.values)
        if (value.tableRunner == null)
          RowSpec(
            <String>['$stem${value.name}'],
            spec.runner,
            spec.timeout,
            value.tableClass ?? spec.stated,
            value.tableClass != null,
          ),
    ];
  }
  final List<FactorValue> lines = <FactorValue>[
    for (final FactorValue value in table.values)
      if (value.tableRunner == null || value.tableRunner == spec.runner) value,
  ];
  if (!table.pack) {
    if (runner.scarce != null && table.each == null) {
      problems.add(Problem('scarce-unpacked',
          'runners.${spec.runner}.scarce: $who walks every value of worlds.${world.name}.factors.${table.name} as a row of its own on a runner this model calls scarce (${runner.scarce}); pack the factor, or state the reason as `each`'));
    }
    return <RowSpec>[
      for (final FactorValue value in lines)
        RowSpec(
          <String>['$stem${value.name}'],
          spec.runner,
          spec.timeout,
          value.tableClass ?? spec.stated,
          value.tableClass != null,
        ),
    ];
  }
  final Check? check = model.checks[head.split('/')[1]];
  if (check == null) {
    problems.add(Problem('no-such-cell', '$who: no check by that name'));
    return const <RowSpec>[];
  }
  final Limits limits = packLimits(world, table, check, runner);
  if (!limits.ok) {
    problems.addAll(limits.problems);
    return const <RowSpec>[];
  }
  final Packed packed = packValues(table, lines, limits.limits);
  problems.addAll(packed.problems);
  if (packed.problems.isNotEmpty) {
    return const <RowSpec>[];
  }
  // One line per packed factor and runner, however many `*` rows it opened.
  final String worldName = world.name;
  final bool counted = machines.any((Machine m) =>
      m.world == worldName && m.factor == table.name && m.runner == spec.runner);
  if (!counted) {
    machines.add(Machine(
      worldName,
      table.name,
      spec.runner,
      packed.packs.length,
      packed.withoutOrder,
    ));
  }
  return <RowSpec>[
    for (final Pack pack in packed.packs)
      RowSpec(
        <String>[for (final FactorValue value in pack.values) '$stem${value.name}'],
        spec.runner,
        spec.timeout,
        pack.values.first.tableClass ?? spec.stated,
        pack.values.first.tableClass != null,
        pack,
        '$stem${pack.name}',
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

/// Puts the rows of [world] on their cells: every cell of a pack carries the
/// row that walks it.
Placement placeRuns(World world, List<RunRow> rows) {
  final Map<String, List<String>> byCell = <String, List<String>>{};
  for (final RunRow row in rows) {
    for (final String cell in row.cells) {
      if (cell.startsWith('${world.name}/')) {
        byCell.putIfAbsent(cell, () => <String>[]).add(row.name);
      }
    }
  }
  return Placement(byCell, const <Problem>[]);
}
