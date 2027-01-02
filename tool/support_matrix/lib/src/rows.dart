/// Derives the CI rows from the model's row specs.
library;

import 'calls.dart';
import 'lock.dart';
import 'space.dart';
import 'hardware.dart';
import 'places.dart';
import 'types.dart';

/// The rows derived from a model, and what is wrong with the specs.
class Derived {
  /// Creates a result.
  const Derived(this.rows, this.problems, [this.notes = const <String>[]]);

  /// What is worth saying about the rows and nothing is wrong with, one line each.
  final List<String> notes;

  /// The rows without a problem, in file order.
  final List<RunRow> rows;

  /// What is wrong with the specs and the checks.
  final List<Problem> problems;
}

/// The text a row key has when a row asks for it as [had] and as [value], or
/// null when they conflict: equal texts are one, and `true` gives way to a
/// specific text, the build of what `true` asks for. [had] is null when the
/// key is not set yet.
String? refineKey(String? had, String value) {
  if (had == null || had == value || (had == 'true' && value != 'false')) {
    return value;
  }
  if (value == 'true' && had != 'false') {
    return had;
  }
  return null;
}

/// One row a `*` spec stands for: the spec, and, for a walk, the ids of every
/// cell the row sits on, the title the walk's title gives it, and the one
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

  /// A one-value row of a walking table: not walked, so it sits in its class's
  /// ordinary block, titled [title] and passing [argWord].
  const _Plan.alone(this.spec, this.title, this.argWord, this.walkSeconds)
      : cells = null;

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

/// Derives each spec's class, name, arguments and row keys.
///
/// A spec with a problem yields no row, except a row over its runner's ceiling,
/// which keeps its row so its check still has one. A spec whose cell ends in `*` is one
/// row per value of the table factor it ends at, each classed by the table's
/// class column and left out when the table names another row's runner. On a
/// table that walks, it is instead one row per walk: the row sits on every
/// cell of its walk, takes its title from the walk's title, and hands the
/// walk's values to the check through the factor's own argument, joined by
/// commas.
///
/// A `*` row over a table factor on a scarce runner that neither walks nor
/// states `each` is a `scarce-unwalked` problem, and walking on a runner the
/// model does not mark scarce without a `walk_why` is `walk-not-scarce`.
/// A check that has a world, is not local and has no row is a
/// `check-not-run` problem. A template needing a number the range [lock]
/// lacks is a `no-number` problem. A row on a runner newer than its range's
/// newest version is `ahead`. A check with `inner_limit_seconds` on a runner that
/// states no `slowdown` is a `no-slowdown` problem, and its row runs at a slowdown of 1.
Derived deriveRows(Model model, [Lock? lock]) {
  // The first pass finds, for each key, the earliest runner that holds a row
  // with it; the second pass classes against that, so list order decides nothing.
  final Map<String, int> firstRunner = <String, int>{};
  _deriveRows(model, lock, firstRunner);
  return _deriveRows(model, lock, firstRunner);
}

Derived _deriveRows(Model model, Lock? lock, Map<String, int> firstRunner) {
  final List<RunRow> rows = <RunRow>[];
  final List<Problem> problems = <Problem>[];
  final List<String> notes = <String>[];
  final Set<String> placed = <String>{};
  final Set<String> names = <String>{};
  final Map<String, Set<RowClass>> stageClasses = <String, Set<RowClass>>{};
  // For the stale words: the checks whose rows a machine could take, those
  // whose rows it does take, and the row entries that do.
  final Set<String> couldUseMac = <String>{};
  final Set<String> usingMac = <String>{};
  final Set<int> macSpecs = <int>{};
  final Set<int> couldSpecs = <int>{};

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
        if (factor.from == FactorSource.runner && !factor.found &&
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
        if (check.title.isNotEmpty) check.title,
        for (final Factor factor in named)
          fill(factor, cell, factor.valueNamed(cell.value(factor.name)).title) ??
              '',
      ];
      // The values the draw finds: no label says them, so the row's name does.
      final List<FactorValue> found = <FactorValue>[
        for (final Factor factor in world.factors)
          if (factor.found && factor.valueNamed(cell.value(factor.name)).hardware != null)
            factor.valueNamed(cell.value(factor.name)),
      ];
      labels.addAll(<String>[for (final FactorValue v in found) v.title]);
      final Map<String, String> keys =
          Map<String, String>.of(check.keys);
      final List<Problem> conflicts = <Problem>[];
      for (final Cell atCell in cellsFound) {
        for (final Factor factor in world.factors) {
          if (factor.from == FactorSource.check) {
            continue;
          }
          final Map<String, String> more = factor
              .valueNamed(atCell.value(factor.name))
              .keysFor(atCell.value);
          for (final MapEntry<String, String> entry in more.entries) {
            final String value = fill(factor, atCell, entry.value) ?? '';
            final String? had = keys[entry.key];
            final String? refined = refineKey(had, value);
            if (refined == null) {
              conflicts.add(Problem('key-conflict',
                  '$who: ${entry.key} is "$had" and "$value"'));
            } else {
              keys[entry.key] = refined;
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
        for (final FactorValue v in found) v.name,
      ].join('\u0000');
      // A factor may name several base choices (`bases`): a row on one of
      // them is not away from base in that factor, so a floor of the second
      // browser is one step from a base. A walk row is classed by its cells:
      // a walk's lines carry no class, so the table's ends decide it.
      final int counted = chosen
          .where((Factor factor) => !factor.isBase(cell.value(factor.name)))
          .length;
      final int order = model.runners.keys.toList().indexOf(spec.runner);
      if (!ahead) {
        firstRunner.update(key, (int seen) => seen < order ? seen : order,
            ifAbsent: () => order);
      }
      final bool repeat = !ahead && firstRunner[key]! < order;
      final bool sampled = !ahead && _sampledByArgued(world, cell);
      final bool onTable = world.factors.any((Factor f) => f.table != null);
      final bool atTableEnd =
          cellsFound.any((Cell atCell) => _atTableEnd(world, atCell));
      final RowClass computed = ahead
          ? RowClass.ahead
          : sampled
              ? RowClass.sample
              : repeat
                  ? RowClass.portability
                  : onTable
                      ? (atTableEnd ? RowClass.base : RowClass.pairwise)
                      : counted + found.length > 1
                          ? RowClass.pairwise
                          // A row on a found value runs on every pull request, beside
                          // the row on whatever comes.
                          : found.isEmpty
                              ? RowClass.base
                              : RowClass.portability;
      // A table's class column may type a line's class, and only to make the
      // row commoner than its computed class: a line that states a commoner
      // class says why in its `why` column. Naming the computed class is no
      // error. A rarer typed class is refused, so a typed class never removes
      // a check from a pull request.
      RowClass rowClass = computed;
      RowClass? typed;
      String? typedWhy;
      for (final Factor factor in world.factors) {
        if (factor.table == null) {
          continue;
        }
        final FactorValue line = factor.valueNamed(cell.value(factor.name));
        if (line.tableClass != null) {
          typed = line.tableClass;
          typedWhy = line.tableWhy;
          break;
        }
      }
      if (typed != null && typed != computed) {
        if (rowClassRarity(typed) >= rowClassRarity(computed)) {
          problems.add(Problem('bad-row-class',
              '$who: the table class "${rowClassName(typed)}" is not commoner than the computed class "${rowClassName(computed)}"; a typed class only makes a row commoner'));
          continue;
        }
        if (typedWhy == null) {
          problems.add(Problem('bad-row-class',
              '$who: the table class "${rowClassName(typed)}" makes the row commoner than "${rowClassName(computed)}" and its line has no why'));
          continue;
        }
        rowClass = typed;
      }

      final String title = plan.title ??
          (labels.isEmpty
              ? ''
              : labels.first +
                  (labels.length > 1 ? ' ${labels.skip(1).join(', ')}' : ''));
      final String mark =
          rowClass == RowClass.base ? '' : ' [${rowClassName(rowClass)}]';
      final String name = '${check.group}: $title (${runner.title})$mark';
      if (!names.add(name)) {
        problems.add(
            Problem('duplicate-row-name', '$who: the name "$name" is taken'));
      }

      final Factor? staging = _stagedOf(chosen);
      final String? stage = staging == null ? null : cell.value(staging.name);
      final String? stageAfter =
          staging == null ? null : _valueBefore(staging, stage!);
      final List<String> args = plan.argWord != null
          ? <String>[plan.argWord!]
          : <String>[
              for (final Factor factor in chosen)
                if (factor.arg != null && (factor.staged || away.contains(factor)))
                  '${factor.arg}=${cell.value(factor.name)}',
            ];
      if (check.innerLimitSeconds != null && runner.slowdown == null) {
        problems.add(Problem('no-slowdown',
            '$who: the check states inner_limit_seconds and the runner ${spec.runner} states no slowdown'));
      }
      final int slowdown = _rowSlow(cell, runner);
      if (check.innerLimitSeconds != null) {
        args.add('SLOWDOWN=$slowdown');
      }
      final int timeoutMinutes = _rowTimeoutMinutes(spec, check, plan, slowdown);
      final int ceiling = runner.ceiling ?? _hostedCeiling;
      if (timeoutMinutes + reportMinutes > ceiling) {
        problems.add(Problem('timeout-over-ceiling',
            '$who: the job takes ${timeoutMinutes + reportMinutes} minutes, over the runner\'s $ceiling; split the walk'));
      }
      final Label? place = model.places.labels[spec.runner];
      final bool claims = place != null && place.os == model.places.claimedOs;
      final Machine? machine = model.places.machineFor(spec.runner);
      VirtualMac? virtualMac;
      String? why;
      if (machine == null) {
        why = 'no virtual Mac for ${spec.runner}';
      } else {
        final Set<String> machineKeys = <String>{
          for (final Machine m in model.places.machines.values) ...m.keys.keys,
        };
        for (final String k in keys.keys.where(machineKeys.contains)) {
          problems.add(Problem('machine-key',
              '$who: $k boots a machine, and the run writes it on a row of a label that has one; remove it'));
        }
        final String? lacked = machine.lackedBy(keys);
        if (lacked == null) {
          couldUseMac.add(check.name);
        }
        // A machine stands for the label: the row's own word about it is read.
        couldSpecs.add(i);
        final String? stated = spec.noVirtualMac ?? check.noVirtualMac;
        if (lacked != null) {
          why = '${machine.name} lacks $lacked: ${machine.lacks[lacked]}';
        } else if (stated != null) {
          why = 'no_virtual_mac: $stated';
        } else {
          usingMac.add(check.name);
          macSpecs.add(i);
          final int minutes = spec.virtualMacMinutes ??
              check.virtualMacMinutes ??
              machine.bootMinutes +
                  machine.slowdown * timeoutMinutes +
                  (model.places.needsLogin(keys) ? machine.loginMinutes : 0);
          if (minutes + reportMinutes > _hostedCeiling) {
            problems.add(Problem('timeout-over-ceiling',
                '$who: the job takes ${minutes + reportMinutes} minutes in ${machine.name}, over the runner\'s $_hostedCeiling; state virtual_mac_minutes or no_virtual_mac'));
          }
          virtualMac = VirtualMac(machine.name, machine.host, minutes, <String>[
            for (final String arg in args)
              check.innerLimitSeconds != null && arg == 'SLOWDOWN=$slowdown'
                  ? 'SLOWDOWN=${slowdown * machine.slowdown}'
                  : arg,
          ], secret: machine.secret);
        }
      }
      // The wall: with the switch on, no row needs a hosted Mac but one that says
      // why and names the roadmap line of the work that would move it.
      if (model.virtualMacs && claims && virtualMac == null) {
        final bool own = spec.noVirtualMac != null;
        if ((own ? spec.noVirtualMac : check.noVirtualMac) == null || (own ? spec.roadmap : check.roadmap) == null) {
          problems.add(Problem('no-virtual-mac',
              '$who: virtual_macs is true and no virtual Mac runs the row ($why); give it a place a machine serves, or state no_virtual_mac with its roadmap line'));
        }
      }
      final bool needsKey = model.places.machines.values.any((Machine m) =>
          m.secret &&
          m.keys.entries.every((MapEntry<String, String> e) => keys[e.key] == e.value));
      if (plan.cells != null && rowClass == RowClass.base) {
        problems.add(Problem('walk-base',
            '$who: a walk is never base; its ends are rows of their own'));
        continue;
      }
      if (stage != null) {
        // The other values of a stage are every value but the stage's, the
        // runner's included: the same check on another system is another group.
        final String group = <String>[
          '${world.name}/${check.name}',
          spec.runner,
          for (final Factor factor in chosen)
            if (!factor.staged) cell.value(factor.name),
        ].join(' ');
        stageClasses.putIfAbsent(group, () => <RowClass>{}).add(rowClass);
      }
      final (Hardware asked, String? clash) = joinHardware(<(String, Hardware)>[
        if (check.hardware != null) ('the check', check.hardware!),
        for (final Factor factor in world.factors)
          if (factor.from != FactorSource.check)
            if (factor.valueNamed(cell.value(factor.name)).hardware case final Hardware h)
              ('the value ${cell.value(factor.name)}', h),
        if (spec.hardware != null) ('the row', spec.hardware!),
      ]);
      if (clash != null) {
        problems.add(Problem('hardware-conflict', '$name: $clash'));
      }
      int draws = 0;
      if (!asked.isEmpty) {
        final String? drawnHost = virtualMac != null
            ? virtualMac.host
            : (model.places.labels[spec.runner]?.drawn ?? false)
                ? spec.runner
                : null;
        final String? place = virtualMac != null
            ? machine!.pace
            : <String?>[
                for (final MapEntry<String, String> e in model.places.paceByKey.entries)
                  if (keys[e.key] != null && keys[e.key] != 'false') e.value,
              ].firstOrNull;
        // A draw can change the answer: the row's runners are many kinds, a
        // wish can be judged there, and the row is one job of its own.
        final bool judgeable = !asked.noMust ||
            (asked.prefer != null && (asked.prefer!.speed == null || place != null));
        draws = drawnHost == null || !judgeable || plan.cells != null || stage != null
            ? 0
            : asked.noMust
                ? model.places.wishDraws
                : model.places.mustDraws;
        if (!asked.noMust && (check.alsoIn.isNotEmpty || check.onlyIn.isNotEmpty)) {
          notes.add('$name: a workflow of the package\'s own judges hardware once and is never drawn');
        }
        final (List<Problem> wrong, List<String> said) = judgeHardware(
          name,
          asked,
          label: spec.runner,
          drawnHost: drawnHost,
          place: place,
          minutes: virtualMac?.timeoutMinutes ?? timeoutMinutes,
          walk: plan.cells != null,
          draws: draws,
          places: model.places,
        );
        problems.addAll(wrong);
        notes.addAll(said);
      }
      rows.add(RunRow(name, rowClass, spec.runner, check.name, args,
          keys, timeoutMinutes, cellIds, plan.cells != null,
          hung: check.hung,
          grant: check.permissions,
          grantWhy: check.permissionsWhy,
          onForks: check.onForks,
          stage: stage,
          stageAfter: stageAfter,
          label: claims ? spec.runner : null,
          virtualMac: virtualMac,
          noVirtualMacWhy: claims ? why : null,
          needsKey: needsKey,
          alsoIn: check.alsoIn,
          onlyIn: check.onlyIn,
          hardware: asked,
          draws: draws));
    }
  }
  for (final MapEntry<String, Set<RowClass>> group in stageClasses.entries) {
    if (group.value.length > 1) {
      problems.add(Problem('stage-mixed-class',
          '${group.key}: its stages are in ${group.value.length} classes; the stages of one cell group take one class, so state each stage in bases or give the stages rows of their own'));
    }
  }

  final Set<String> run = <String>{for (final RunRow row in rows) row.check};
  for (final Check check in model.checks.values) {
    if (check.world != null && !check.isLocal && !run.contains(check.name)) {
      problems.add(Problem('check-not-run', '${check.name} has no row'));
    }
    if (check.noVirtualMac != null && !couldUseMac.contains(check.name)) {
      problems.add(Problem('stale-no-virtual-mac',
          'checks.${check.name}.no_virtual_mac: none of its rows would run in a machine anyway'));
    }
    if (check.virtualMacMinutes != null && !usingMac.contains(check.name)) {
      problems.add(Problem('stale-virtual-mac-minutes',
          'checks.${check.name}.virtual_mac_minutes: none of its rows runs in a machine'));
    }
  }
  for (int i = 0; i < model.rows.length; i++) {
    if (model.rows[i].noVirtualMac != null && !couldSpecs.contains(i)) {
      problems.add(Problem('stale-no-virtual-mac',
          'rows[$i].no_virtual_mac: the row would run in no machine anyway'));
    }
    if (model.rows[i].virtualMacMinutes != null && !macSpecs.contains(i)) {
      problems.add(Problem('stale-virtual-mac-minutes',
          'rows[$i].virtual_mac_minutes: the row runs in no machine'));
    }
  }
  return Derived(rows, problems, notes);
}

/// Whether the first rule of [world] that holds on [cell] is argued with a
/// `rests_on`: a row there tests the assumption the argument makes, so it is a
/// sample. The verdict judges the same rule first-holding.
bool _sampledByArgued(World world, Cell cell) {
  for (final Rule rule in world.rules) {
    if (rule.at.holds(cell)) {
      return rule.verdict == Verdict.argued && rule.restsOn.isNotEmpty;
    }
  }
  return false;
}

/// Whether [cell] takes the first or the last value of a table factor it
/// reads. The ends of a table are base; the lines between are pairwise.
bool _atTableEnd(World world, Cell cell) {
  for (final Factor factor in world.factors) {
    if (factor.table == null) {
      continue;
    }
    final String value = cell.value(factor.name);
    if (value == factor.values.first.name || value == factor.values.last.name) {
      return true;
    }
  }
  return false;
}

/// The longest job a hosted runner takes, in minutes.
const int _hostedCeiling = 360;

/// A row's job timeout_minutes in minutes: its healthy timeout_minutes plus one full expiry of
/// its check's inner bound, scaled by the row's [slowdown] factor and rounded up
/// to the minute. A check with no inner bound has the healthy timeout_minutes alone.
int _rowTimeoutMinutes(RowSpec spec, Check check, _Plan plan, int slowdown) {
  final int healthy = _healthyTimeout(spec, check, plan);
  final int? inner = check.innerLimitSeconds;
  if (inner == null) {
    return healthy;
  }
  return healthy + (inner * slowdown + 59) ~/ 60;
}

/// The factor a row's bounds are multiplied by: its runner's `slowdown` times the
/// `slowdown` of every factor value on its cell that states one, a missing one
/// counting 1, times the first matching `slowdowns` rule's factor. A walk row's
/// cells differ only in the walked value, which comes from a table and carries
/// no `slowdown`, so the first cell stands for all.
int _rowSlow(Cell cell, Runner runner) {
  int slowdown = runner.slowdown ?? 1;
  for (final Factor factor in cell.world.factors) {
    slowdown *= factor.valueNamed(cell.value(factor.name)).slowdown ?? 1;
  }
  for (final SlowdownRule rule in cell.world.slowdowns) {
    if (rule.at.holds(cell)) {
      slowdown *= rule.slowdown;
      break;
    }
  }
  return slowdown;
}

/// A row's healthy job timeout_minutes in minutes: its own when it states one, else
/// its check's. A row that takes walk values adds, for each of its values, the
/// seconds that value may take, rounded up to the minute once for the whole
/// row: a walk row takes every value of its walk, a one-value row takes one.
int _healthyTimeout(RowSpec spec, Check check, _Plan plan) {
  if (spec.timeoutMinutes != null) {
    return spec.timeoutMinutes!;
  }
  final int? seconds = plan.walkSeconds;
  if (seconds == null) {
    return check.timeoutMinutes;
  }
  return check.timeoutMinutes + ((plan.cells?.length ?? 1) * seconds + 59) ~/ 60;
}

/// The plan of a row line that names one cell: the row itself, and, where the
/// cell is one value of a table that walks, named and timed as the one-value
/// rows that the `*` row makes of that table.
_Plan _ownLine(Model model, RowSpec spec) {
  final int slash = spec.cell.indexOf('/');
  for (final World world in model.worlds) {
    if (slash < 0 || world.name != spec.cell.substring(0, slash)) continue;
    final TableSource? source = world.factors.last.table;
    if (source == null || source.walks == null) continue;
    final String last = spec.cell.substring(spec.cell.lastIndexOf('/') + 1);
    for (final FactorValue value in world.factors.last.values) {
      if (value.name == last) {
        return _Plan.alone(spec, value.title, '${world.factors.last.arg}=${value.name}', source.walkSeconds);
      }
    }
  }
  return _Plan(spec);
}

/// The `roadmap` lines of rows and checks that state why they stay out of a
/// machine and that [roadmapText] no longer holds: the day the work is struck
/// from the roadmap, the exception stops standing.
List<Problem> roadmapProblems(Model model, String? roadmapText) {
  final Map<String, String> named = <String, String>{
    for (int i = 0; i < model.rows.length; i++)
      if (model.rows[i].roadmap != null) 'rows[$i]': model.rows[i].roadmap!,
    for (final Check check in model.checks.values)
      if (check.roadmap != null) 'checks.${check.name}': check.roadmap!,
  };
  return <Problem>[
    for (final MapEntry<String, String> line in named.entries)
      if (!(roadmapText?.contains(line.value) ?? false))
        Problem('no-virtual-mac-roadmap', '${line.key} names "${line.value}", which the roadmap does not contain'),
  ];
}

/// The row plans [spec] stands for: itself, unless its cell ends in `*`,
/// which is one row per value of the table factor it ends at — or, on a
/// table that walks, one row per walk, sitting on every cell of the walk in
/// the table's order, plus one row of its own for the table's first and last
/// value and for each value typed `base`. A column of `runner` limits the
/// value to one runner key. A `*` row over a table factor on a scarce runner
/// that says neither `walks` nor `each`, and walking on a runner that is not
/// scarce without a `walk_why`, are problems.
List<_Plan> _expandSpec(Model model, RowSpec spec, List<Problem> problems) {
  if (!spec.cell.endsWith('/*')) {
    return <_Plan>[_ownLine(model, spec)];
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
  if (world == null ||
      (world.factors.last.table == null && !world.factors.last.staged)) {
    problems.add(Problem('no-such-cell',
        '$who: "*" stands for the world\'s last factor, which reads no table and stages no values'));
    return const <_Plan>[];
  }
  if (world.factors.last.staged) {
    final String stageHead = spec.cell.substring(0, spec.cell.length - 1);
    return <_Plan>[
      for (final FactorValue value in world.factors.last.values)
        _Plan(spec.withCell('$stageHead${value.name}')),
    ];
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
  // A value with a row line of its own on this runner is that line's alone.
  final Set<String> own = <String>{
    for (final RowSpec other in model.rows)
      if (other.runner == spec.runner && other.cell.startsWith(head)) other.cell.substring(head.length),
  };
  final List<FactorValue> lines = <FactorValue>[
    for (final FactorValue value in table.values)
      if (!own.contains(value.name) &&
          (!filter ||
              value.tableRunner == null ||
              value.tableRunner == spec.runner))
        value,
  ];
  if (source.walks == null) {
    return <_Plan>[
      for (final FactorValue value in lines)
        _Plan(spec.withCell('$head${value.name}')),
    ];
  }
  // A walk is never base. The table's first and last value, and a value typed
  // `base`, leave their walks and run one value each, on its own cell, in the
  // ordinary block of its class. The other values group by walk, in table
  // order, one walk row per walk, which is pairwise.
  final String firstName = table.values.first.name;
  final String lastName = table.values.last.name;
  final List<_Plan> plans = <_Plan>[
    for (final FactorValue value in lines)
      if (value.name == firstName ||
          value.name == lastName ||
          value.tableClass == RowClass.base)
        _Plan.alone(
          spec.withCell('$head${value.name}'),
          value.title,
          '${table.arg}=${value.name}',
          source.walkSeconds,
        ),
  ];
  final List<String> order = <String>[];
  final Map<String, List<FactorValue>> groups = <String, List<FactorValue>>{};
  for (final FactorValue value in lines) {
    if (value.name == firstName ||
        value.name == lastName ||
        value.tableClass == RowClass.base) {
      continue;
    }
    final String walk = value.tableWalk!;
    if (!groups.containsKey(walk)) {
      order.add(walk);
      groups[walk] = <FactorValue>[];
    }
    groups[walk]!.add(value);
  }
  for (final String walk in order) {
    final List<FactorValue> members = groups[walk]!;
    plans.add(_Plan.walk(
      spec.withCell('$head${members.first.name}'),
      <String>[for (final FactorValue v in members) '$head${v.name}'],
      source.walkTitle!.replaceAll('{${source.walks}}', walk),
      '${table.arg}=${members.map((FactorValue v) => v.name).join(',')}',
      source.walkSeconds,
    ));
  }
  return plans;
}

/// The staged factor among [factors], or null when none stages.
Factor? _stagedOf(List<Factor> factors) {
  for (final Factor factor in factors) {
    if (factor.staged) {
      return factor;
    }
  }
  return null;
}

/// The value of [factor] listed before [value], or null for the first value.
String? _valueBefore(Factor factor, String value) {
  final int at = factor.valueNames.indexOf(value);
  return at <= 0 ? null : factor.values[at - 1].name;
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
