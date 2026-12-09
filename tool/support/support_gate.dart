/// The support gate: checks that every cell a package's support model allows
/// is proven or argued.
///
/// The commands are `check`, `suggest WORLD` and `cell ID`, each with the
/// options `--model PATH` and `--workflow PATH`. Exits 0 when clean, 1 on
/// problems, 2 on a usage error or an unreadable model.
library;

import 'dart:io';

import 'src/coverage.dart';
import 'src/model.dart';
import 'src/rows.dart';
import 'src/space.dart';
import 'src/types.dart';
import 'src/verdict.dart';

const String _usage = 'usage: support_gate.dart <check | suggest WORLD | cell ID>'
    ' [--model PATH] [--workflow PATH]';

const int _maxPerKind = 20;

/// Runs the gate on the command line [args].
void main(List<String> args) {
  exitCode = _run(args);
}

int _run(List<String> args) {
  String modelPath = 'tool/support.yaml';
  String workflowPath = '.github/workflows/full-test.yml';
  final List<String> positional = <String>[];
  for (int i = 0; i < args.length; i++) {
    final String arg = args[i];
    if (arg == '--model' || arg == '--workflow') {
      if (i + 1 >= args.length) {
        return _usageError('$arg needs a path');
      }
      i++;
      if (arg == '--model') {
        modelPath = args[i];
      } else {
        workflowPath = args[i];
      }
    } else if (arg.startsWith('--')) {
      return _usageError('unknown option $arg');
    } else {
      positional.add(arg);
    }
  }
  if (positional.isEmpty) {
    return _usageError('a command is needed');
  }
  final String command = positional.first;
  final int expected = switch (command) {
    'check' => 1,
    'suggest' || 'cell' => 2,
    _ => 0,
  };
  if (expected == 0) {
    return _usageError('unknown command $command');
  }
  if (positional.length != expected) {
    return _usageError('wrong number of arguments for $command');
  }

  final Model model;
  final List<Row> rows;
  try {
    model = parseModel(_read(modelPath));
    rows = parseRows(_read(workflowPath));
  } on FormatException catch (error) {
    stderr.writeln('support: ${error.message}');
    return 2;
  } on FileSystemException catch (error) {
    stderr.writeln('support: ${error.message}: ${error.path}');
    return 2;
  }

  switch (command) {
    case 'check':
      return _check(model, rows);
    case 'suggest':
      return _suggest(model, rows, positional[1]);
    default:
      return _cell(model, positional[1]);
  }
}

int _usageError(String message) {
  stderr.writeln('support: $message');
  stderr.writeln(_usage);
  return 2;
}

String _read(String path) => File(path).readAsStringSync();

int _check(Model model, List<Row> rows) {
  String? roadmapText;
  final String? roadmapPath = model.roadmap;
  if (roadmapPath != null && File(roadmapPath).existsSync()) {
    roadmapText = _read(roadmapPath);
  }
  final List<WorldReport> reports = <WorldReport>[
    for (final World world in model.worlds)
      judge(model, world, rows, roadmapText),
  ];
  for (final WorldReport report in reports) {
    stdout.writeln(_summary(report));
  }
  int total = 0;
  for (final WorldReport report in reports) {
    total += report.problems.length;
    _printProblems(report.problems);
  }
  if (total == 0) {
    stdout.writeln('support: ok');
    return 0;
  }
  stdout.writeln('support: FAIL ($total problems)');
  return 1;
}

String _summary(WorldReport report) {
  final Map<Proof?, int> counts = <Proof?, int>{};
  for (final Verdict verdict in report.verdicts) {
    counts[verdict.proof] = (counts[verdict.proof] ?? 0) + 1;
  }
  final List<String> parts = <String>[
    for (final Proof proof in Proof.values)
      if ((counts[proof] ?? 0) > 0) '${proof.name} ${counts[proof]}',
  ];
  final int unjudged = counts[null] ?? 0;
  if (unjudged > 0) {
    parts.add('no verdict $unjudged');
  }
  final String tail = parts.isEmpty ? '' : ': ${parts.join(', ')}';
  return 'support: ${report.world.name}: ${report.combinations} combinations, '
      '${report.verdicts.length} exist$tail';
}

void _printProblems(List<Problem> problems) {
  final Map<String, List<Problem>> byKind = <String, List<Problem>>{};
  for (final Problem problem in problems) {
    byKind.putIfAbsent(problem.kind, () => <Problem>[]).add(problem);
  }
  for (final MapEntry<String, List<Problem>> entry in byKind.entries) {
    for (final Problem problem in entry.value.take(_maxPerKind)) {
      stderr.writeln('ERROR ${problem.kind}: ${problem.message}');
    }
    final int more = entry.value.length - _maxPerKind;
    if (more > 0) {
      stderr.writeln('ERROR ${entry.key}: and $more more');
    }
  }
}

int _suggest(Model model, List<Row> rows, String worldName) {
  World? world;
  for (final World candidate in model.worlds) {
    if (candidate.name == worldName) {
      world = candidate;
    }
  }
  if (world == null) {
    return _usageError('no world named $worldName');
  }
  final Placement placement = placeRows(model, world, rows);
  final List<Cell> cells =
      suggest(world, existing(world), placement.rowsByCellId.keys.toSet());
  for (final Cell cell in cells) {
    stdout.writeln(cell.id);
  }
  return 0;
}

int _cell(Model model, String id) {
  final int slash = id.indexOf('/');
  World? world;
  if (slash > 0) {
    for (final World candidate in model.worlds) {
      if (candidate.name == id.substring(0, slash)) {
        world = candidate;
      }
    }
  }
  Cell? cell;
  if (world != null) {
    for (final Cell candidate in combinations(world)) {
      if (candidate.id == id) {
        cell = candidate;
      }
    }
  }
  if (world == null || cell == null) {
    stderr.writeln('support: no such cell: $id');
    return 1;
  }
  for (final Never never in world.never) {
    if (never.at.holds(cell)) {
      stderr.writeln('support: $id does not exist: ${never.why}');
      return 1;
    }
  }

  final StringBuffer make = StringBuffer('make ${world.runs.first}');
  final List<String> machine = <String>[];
  final List<String> row = <String>[];
  for (int i = 0; i < world.factors.length; i++) {
    final Factor factor = world.factors[i];
    final String value = cell.values[i];
    final bool base = value == factor.values.first;
    switch (factor.from) {
      case MachineBinding():
        machine.add('${factor.name}=$value');
      case ArgBinding(:final String name):
        if (!base) {
          make.write(' $name=$value');
        }
      case RowBinding(:final String key):
        if (!base) {
          row.add('$key=$value');
        }
    }
  }
  stdout.writeln(make);
  if (machine.isNotEmpty) {
    stdout.writeln('machine: ${machine.join(', ')}');
  }
  if (row.isNotEmpty) {
    stdout.writeln('row: ${row.join(', ')}');
  }
  return 0;
}
