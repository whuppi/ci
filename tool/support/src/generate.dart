/// Writes the text blocks the workflows and the Makefile carry.
library;

import 'space.dart';
import 'types.dart';

/// The generated blocks by name, and what stopped a part of them.
class Generated {
  /// Creates a result.
  const Generated(this.blocks, this.problems);

  /// Block name to its text; every text ends in a newline.
  final Map<String, String> blocks;

  /// What is wrong with the model for the blocks.
  final List<Problem> problems;
}

/// The paths every path filter lists besides the model's own globs.
const List<String> _alwaysListed = <String>['Makefile', '.github/**', 'tool/**'];

/// Generates the blocks `matrix`, `fast`, `paths` and `make-check`.
///
/// A check whose base cell does not exist is a `no-base-cell` problem and
/// has no line in `fast`.
Generated generateBlocks(Model model, List<RunRow> rows) {
  final List<Problem> problems = <Problem>[];
  final List<Check> inCheck = <Check>[
    for (final Check check in model.checks.values)
      if (!check.isLocal && check.inCheck == null) check,
  ];

  final List<String> matrix = <String>[
    for (final RunRow row in rows)
      '- { ${<String>[
        'name: "${row.name}"',
        'runner: ${row.runner}',
        'make: ${row.check}',
        if (row.args.isNotEmpty) 'args: "${row.args.join(' ')}"',
        for (final MapEntry<String, String> c in row.capabilities.entries)
          '${c.key}: ${c.value}',
        'timeout: ${row.timeout}',
        'class: ${rowClassName(row.rowClass)}',
      ].join(', ')} }',
  ];

  final List<String> fast = <String>[];
  for (final Check check in inCheck) {
    final Map<String, String>? capabilities = _baseCapabilities(model, check, problems);
    if (capabilities == null) {
      continue;
    }
    fast.add('- { ${<String>[
      'name: "${check.label}"',
      'make: ${check.name}',
      'paths: "${check.paths.join(' ')}"',
      for (final MapEntry<String, String> c in capabilities.entries)
        '${c.key}: ${c.value}',
      'timeout: ${check.timeout}',
    ].join(', ')} }');
  }

  final List<String> paths = <String>[];
  for (final MapEntry<String, List<String>> entry in model.paths.entries) {
    paths.add('${entry.key}:');
    for (final String glob in <String>[
      ...entry.value,
      for (final String extra in _alwaysListed)
        if (!entry.value.contains(extra)) extra,
    ]) {
      paths.add("  - '$glob'");
    }
  }

  return Generated(<String, String>{
    'matrix': _lines(matrix),
    'fast': _lines(fast),
    'paths': _lines(paths),
    'make-check': 'check: ${inCheck.map((Check c) => c.name).join(' ')}\n',
  }, problems);
}

/// The class as written in the matrix: `base`, `portability` or `pair-wise`.
String rowClassName(RowClass rowClass) => switch (rowClass) {
      RowClass.base => 'base',
      RowClass.portability => 'portability',
      RowClass.pairWise => 'pair-wise',
    };

String _lines(List<String> lines) =>
    lines.isEmpty ? '' : '${lines.join('\n')}\n';

/// The capabilities of [check]'s base cell, or null after a problem.
Map<String, String>? _baseCapabilities(
  Model model,
  Check check,
  List<Problem> problems,
) {
  final Map<String, String> capabilities =
      Map<String, String>.of(check.capabilities);
  final String? worldName = check.world;
  if (worldName == null) {
    return capabilities;
  }
  final World world = model.worlds.firstWhere((World w) => w.name == worldName);
  final Runner? first = model.runners.values.isEmpty
      ? null
      : model.runners.values.first;
  final List<String> values = <String>[];
  for (final Factor factor in world.factors) {
    switch (factor.from) {
      case FactorSource.check:
        values.add(check.name);
      case FactorSource.runner:
        final String? value = first?.at[factor.name];
        if (value == null) {
          problems.add(Problem('no-base-cell',
              '${check.name}: the first runner has no ${factor.name}'));
          return null;
        }
        values.add(value);
      case FactorSource.free:
        values.add(factor.values.first.name);
    }
  }
  final Cell base = Cell(world, values);
  final bool exists = existing(world).any((Cell c) => c == base);
  if (!exists) {
    problems.add(Problem('no-base-cell',
        '${check.name}: the base cell ${base.id} does not exist'));
    return null;
  }
  for (int i = 0; i < world.factors.length; i++) {
    final Factor factor = world.factors[i];
    if (factor.from != FactorSource.check) {
      capabilities.addAll(factor.valueNamed(values[i]).capabilities);
    }
  }
  return capabilities;
}
