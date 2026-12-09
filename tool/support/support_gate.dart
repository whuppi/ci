/// The support gate: checks that every cell a package's support model allows
/// is proven or argued, and writes the blocks the model generates.
///
/// The commands are `check`, `write`, `rows`, `block NAME`, `suggest WORLD`
/// and `cell ID`, each with the option `--model PATH`. Exits 0 when clean, 1
/// on problems, 2 on a usage error or an unreadable model.
library;

import 'dart:io';

import 'src/coverage.dart';
import 'src/files.dart';
import 'src/generate.dart';
import 'src/model.dart';
import 'src/rows.dart';
import 'src/space.dart';
import 'src/types.dart';
import 'src/verdict.dart';

const String _usage =
    'usage: support_gate.dart <check | write | rows | block NAME | suggest WORLD'
    ' | cell ID> [--model PATH]';

const int _maxPerKind = 20;

/// Runs the gate on the command line [args].
void main(List<String> args) {
  exitCode = _run(args);
}

int _run(List<String> args) {
  String modelPath = 'tool/support.yaml';
  final List<String> positional = <String>[];
  for (int i = 0; i < args.length; i++) {
    final String arg = args[i];
    if (arg == '--model') {
      if (i + 1 >= args.length) {
        return _usageError('$arg needs a path');
      }
      i++;
      modelPath = args[i];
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
    'check' || 'write' || 'rows' => 1,
    'suggest' || 'cell' || 'block' => 2,
    _ => 0,
  };
  if (expected == 0) {
    return _usageError('unknown command $command');
  }
  if (positional.length != expected) {
    return _usageError('wrong number of arguments for $command');
  }

  final Model model;
  try {
    model = parseModel(File(modelPath).readAsStringSync());
  } on FormatException catch (error) {
    stderr.writeln('support: ${error.message}');
    return 2;
  } on FileSystemException catch (error) {
    stderr.writeln('support: ${error.message}: ${error.path}');
    return 2;
  }

  switch (command) {
    case 'check':
      return _check(model);
    case 'write':
      return _write(model);
    case 'rows':
      return _rows(model);
    case 'block':
      return _block(model, positional[1]);
    case 'suggest':
      return _suggest(model, positional[1]);
    default:
      return _cell(model, positional[1]);
  }
}

int _usageError(String message) {
  stderr.writeln('support: $message');
  stderr.writeln(_usage);
  return 2;
}

int _check(Model model) {
  String? roadmapText;
  final String? roadmapPath = model.roadmap;
  if (roadmapPath != null && File(roadmapPath).existsSync()) {
    roadmapText = File(roadmapPath).readAsStringSync();
  }
  final Derived derived = deriveRows(model);
  final Generated generated = generateBlocks(model, derived.rows);
  final List<WorldReport> reports = <WorldReport>[
    for (final World world in model.worlds)
      judge(world, derived.rows, roadmapText),
  ];
  for (final WorldReport report in reports) {
    stdout.writeln(_summary(report));
  }
  final List<Problem> problems = <Problem>[
    ...derived.problems,
    ...generated.problems,
    for (final WorldReport report in reports) ...report.problems,
  ];
  for (final String path in model.generated) {
    final String? text = readGenerated(path, problems);
    if (text == null) {
      continue;
    }
    final String after = rewrite(text, generated.blocks, problems, path);
    if (after != text) {
      final Map<String, String> was = blocksIn(text);
      final Map<String, String> now = blocksIn(after);
      final List<String> names = <String>[
        for (final String name in now.keys)
          if (was[name] != now[name]) name,
      ];
      problems.add(Problem('stale-block', '$path: ${names.join(', ')}'));
    }
  }
  _printProblems(problems);
  if (problems.isEmpty) {
    stdout.writeln('support: ok');
    return 0;
  }
  stdout.writeln('support: FAIL (${problems.length} problems)');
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

int _write(Model model) {
  final Derived derived = deriveRows(model);
  final Generated generated = generateBlocks(model, derived.rows);
  final List<Problem> problems = <Problem>[
    ...derived.problems,
    ...generated.problems,
  ];
  final Map<String, String> changed = <String, String>{};
  for (final String path in model.generated) {
    final String? text = readGenerated(path, problems);
    if (text == null) {
      continue;
    }
    final String after = rewrite(text, generated.blocks, problems, path);
    if (after != text) {
      changed[path] = after;
    }
  }
  if (problems.isNotEmpty) {
    _printProblems(problems);
    stdout.writeln('support: nothing written (${problems.length} problems)');
    return 1;
  }
  for (final MapEntry<String, String> entry in changed.entries) {
    File(entry.key).writeAsStringSync(entry.value);
    stdout.writeln(entry.key);
  }
  return 0;
}

int _rows(Model model) {
  final Derived derived = deriveRows(model);
  for (final RunRow row in derived.rows) {
    stdout.writeln(<String>[
      row.name,
      rowClassName(row.rowClass),
      row.runner,
      row.check,
      row.args.isEmpty ? '-' : row.args.join(' '),
      row.capabilities.isEmpty ? '-' : _capabilityText(row.capabilities),
      '${row.timeout}',
      row.cell,
    ].join(' | '));
  }
  _printProblems(derived.problems);
  return derived.problems.isEmpty ? 0 : 1;
}

String _capabilityText(Map<String, String> capabilities) => capabilities.entries
    .map((MapEntry<String, String> e) => '${e.key}: ${e.value}')
    .join(', ');

int _block(Model model, String name) {
  final Derived derived = deriveRows(model);
  final Generated generated = generateBlocks(model, derived.rows);
  final String? text = generated.blocks[name];
  if (text == null) {
    return _usageError('no block named $name');
  }
  stdout.write(text);
  final List<Problem> problems = <Problem>[
    ...derived.problems,
    ...generated.problems,
  ];
  _printProblems(problems);
  return problems.isEmpty ? 0 : 1;
}

int _suggest(Model model, String worldName) {
  World? world;
  for (final World candidate in model.worlds) {
    if (candidate.name == worldName) {
      world = candidate;
    }
  }
  if (world == null) {
    return _usageError('no world named $worldName');
  }
  final Derived derived = deriveRows(model);
  final Placement placement = placeRuns(world, derived.rows);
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

  final Check check = model.checks[cell.value(world.checkFactor.name)]!;
  final StringBuffer make = StringBuffer('make ${check.name}');
  final List<String> runner = <String>[];
  final Map<String, String> capabilities =
      Map<String, String>.of(check.capabilities);
  for (int i = 0; i < world.factors.length; i++) {
    final Factor factor = world.factors[i];
    final String value = cell.values[i];
    switch (factor.from) {
      case FactorSource.check:
        break;
      case FactorSource.runner:
        runner.add('${factor.name}=$value');
      case FactorSource.free:
        final String? arg = factor.arg;
        if (arg != null && value != factor.values.first.name) {
          make.write(' $arg=$value');
        }
    }
    if (factor.from != FactorSource.check) {
      capabilities.addAll(factor.valueNamed(value).capabilities);
    }
  }
  stdout.writeln(make);
  if (runner.isNotEmpty) {
    stdout.writeln('runner: ${runner.join(', ')}');
  }
  if (capabilities.isNotEmpty) {
    stdout.writeln('capabilities: ${_capabilityText(capabilities)}');
  }
  return 0;
}
