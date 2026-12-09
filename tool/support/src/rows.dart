/// Reads CI matrix rows and places them on cells.
library;

import 'package:yaml/yaml.dart';

import 'space.dart';
import 'types.dart';

/// Reads every row under `jobs.<any>.strategy.matrix.include` that has the
/// keys `name`, `runner` and `make`.
///
/// Throws a [FormatException] when a row's `args` holds a pair without `=`.
List<Row> parseRows(String workflowYaml) {
  final Object? root = loadYaml(workflowYaml);
  final List<Row> rows = <Row>[];
  final Object? jobs = _child(root, 'jobs');
  if (jobs is! YamlMap) {
    return rows;
  }
  for (final MapEntry<Object?, Object?> job in jobs.entries) {
    final Object? include =
        _child(_child(_child(job.value, 'strategy'), 'matrix'), 'include');
    if (include is! YamlList) {
      continue;
    }
    for (final Object? item in include) {
      if (item is! YamlMap ||
          !item.containsKey('name') ||
          !item.containsKey('runner') ||
          !item.containsKey('make')) {
        continue;
      }
      rows.add(_row(item, '${job.key}'));
    }
  }
  return rows;
}

Object? _child(Object? node, String key) => node is YamlMap ? node[key] : null;

Row _row(YamlMap item, String job) {
  final String name = '${item['name']}';
  final Map<String, String> args = <String, String>{};
  final Map<String, String> keys = <String, String>{};
  for (final MapEntry<Object?, Object?> entry in item.entries) {
    final String key = '${entry.key}';
    if (key == 'name' || key == 'runner' || key == 'make') {
      continue;
    }
    if (key == 'args') {
      final String text = '${entry.value}';
      for (final String pair
          in text.split(RegExp(r'\s+')).where((String s) => s.isNotEmpty)) {
        final int at = pair.indexOf('=');
        if (at < 0) {
          throw FormatException(
              'jobs.$job: row "$name" has an arg without "=": "$pair"');
        }
        args[pair.substring(0, at)] = pair.substring(at + 1);
      }
    } else {
      keys[key] = '${entry.value}';
    }
  }
  return Row(name, '${item['runner']}', '${item['make']}', args, keys);
}

/// Puts each row whose `make` is one of the world's `runs` on its cell.
///
/// A row with a problem is placed nowhere.
Placement placeRows(Model model, World world, List<Row> rows) {
  final Set<String> existingIds = <String>{
    for (final Cell cell in existing(world)) cell.id,
  };
  final Map<String, List<String>> byCell = <String, List<String>>{};
  final List<Problem> problems = <Problem>[];

  for (final Row row in rows) {
    if (!world.runs.contains(row.make)) {
      continue;
    }
    final List<String> values = <String>[];
    String? failure;
    String kind = '';
    for (final Factor factor in world.factors) {
      final Binding from = factor.from;
      String? value;
      switch (from) {
        case MachineBinding():
          final Map<String, String>? machine = model.machines[row.runner];
          if (machine == null) {
            kind = 'unknown-runner';
            failure = 'row "${row.name}": runner "${row.runner}" is not in machines';
          } else if (!machine.containsKey(factor.name)) {
            kind = 'machine-lacks-factor';
            failure = 'row "${row.name}": machine "${row.runner}" has no value '
                'for "${factor.name}"';
          } else {
            value = machine[factor.name];
          }
        case ArgBinding(:final String name):
          value = row.args[name] ?? factor.values.first;
        case RowBinding(:final String key):
          value = row.keys[key] ?? factor.values.first;
      }
      if (failure != null) {
        break;
      }
      if (value == null || !factor.values.contains(value)) {
        kind = 'bad-value';
        failure = 'row "${row.name}": "$value" is not a value of '
            '"${factor.name}"';
        break;
      }
      values.add(value);
    }
    if (failure != null) {
      problems.add(Problem(kind, failure));
      continue;
    }
    final Cell cell = Cell(world, values);
    if (!existingIds.contains(cell.id)) {
      problems.add(Problem(
          'row-on-never', 'row "${row.name}" sits on ${cell.id}, which cannot exist'));
      continue;
    }
    byCell.putIfAbsent(cell.id, () => <String>[]).add(row.name);
  }
  return Placement(byCell, problems);
}
