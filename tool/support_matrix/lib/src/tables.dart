/// Fills a model's table factors from the table files they name.
///
/// A table file holds one line per value, its columns tab-separated, and a
/// machine-read header line naming the columns in order:
/// `# columns: <name> <name> …`. The model maps the columns it needs — which
/// names the values, which labels them, which classes them, which keys
/// they set — and a column named `runner` limits its line to that runner's
/// rows. The tool knows no row key, no file name and no column meaning.
library;

import 'dart:io';

import 'script_limits.dart';
import 'types.dart';

/// Reads the text of a table file.
typedef TableText = String Function(String path);

/// The model with its table factors filled, and what the tables got wrong.
class Expanded {
  /// Creates a result.
  const Expanded(this.model, this.problems);

  /// The model with every table factor's values read.
  final Model model;

  /// The `bad-table` and `walk-gap` problems; with any, the model is unusable.
  final List<Problem> problems;
}

final RegExp _columnsLine = RegExp(r'^#\s*columns:(.+)$');
final RegExp _placeholder = RegExp(r'\{([^{}]*)\}');
final RegExp _namePattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

/// The class a table's class column may type, which is `base` alone: a line
/// typed `base` is commoner than the walk or the line between the ends it
/// would otherwise sit in. Every other class is computed, never typed.
RowClass? _classWord(String word) =>
    word == rowClassName(RowClass.base) ? RowClass.base : null;

/// Fills every table factor of [model] from its file. [readFile] gives a
/// file's text; the default reads the disk under the current folder, and a
/// file that is not there throws, as a missing `row_keys` file does.
///
/// Each bad table is a `bad-table` problem naming the factor, the file and
/// the line: a file with no `# columns:` line or no line of values, a mapped
/// column or a `{column}` placeholder the header lacks, a line with another
/// number of fields, a value that is not a name, a value listed twice, an
/// unknown class word, a line whose walk-column value is empty, and a filled
/// text that is not safe text. A walk whose lines are not adjacent in the
/// table is a `walk-gap` problem: a row runs its walk in the table's order,
/// and a line of another walk between two of its own means the walk would
/// come back to the walk after the machine has moved on. A table types only
/// `base`, and `pairwise` is never written, since a walk is pairwise already
/// and a line between the ends is computed; a `bad-table` problem names each.
/// A walking table's first and last line and a line typed `base` leave their
/// walks as rows of their own (`rows.dart`).
Expanded expandTables(Model model, {TableText? readFile}) {
  final List<Problem> problems = <Problem>[];
  final TableText read = readFile ?? _readFile;
  bool changed = false;
  final List<World> worlds = <World>[];
  for (final World world in model.worlds) {
    final List<Factor> factors = <Factor>[];
    for (final Factor factor in world.factors) {
      if (factor.table == null) {
        factors.add(factor);
        continue;
      }
      changed = true;
      factors.add(_fill(world, factor, read, problems));
    }
    worlds.add(changed
        ? World(
            world.name,
            factors,
            world.never,
            world.independent,
            world.allCombinations,
            world.rules,
            world.view,
            artifacts: world.artifacts,
            slowdowns: world.slowdowns,
          )
        : world);
  }
  if (!changed) {
    return Expanded(model, problems);
  }
  return Expanded(
    Model(
      model.runners,
      model.checks,
      worlds,
      model.rows,
      model.roadmap,
      model.generated,
      lock: model.lock,
      doc: model.doc,
      docLink: model.docLink,
      probe: model.probe,
      rowSteps: model.rowSteps,
      strangersSource: model.strangersSource,
      rowKeys: model.rowKeys,
      ranges: model.ranges,
      claims: model.claims,
      seams: model.seams,
      source: model.source,
      names: model.names,
      exceptions: model.exceptions,
      extraCalls: model.extraCalls,
      unread: model.unread,
      places: model.places,
      virtualMacs: model.virtualMacs,
    ),
    problems,
  );
}

String _readFile(String path) {
  final File file = File(path);
  if (!file.existsSync()) {
    throw FormatException('values_from: $path does not exist');
  }
  return file.readAsStringSync();
}

/// [text] as safe text, or null saying why it is not: no quote, backslash,
/// hash or control character, and no brace outside {floor} and {newest} when
/// [templates].
String? _refuse(String text, {required bool templates}) {
  if (text.contains('"') || text.contains(r'\') || text.contains('#')) {
    return 'holds a ", a \\ or a #';
  }
  if (text.codeUnits.any((int c) => c < 0x20 || c == 0x7f)) {
    return 'holds a control character';
  }
  final String rest = text.replaceAll(RegExp(r'\{(floor|newest)\}'), '');
  if (rest != text && !templates) {
    return 'holds a template and the factor has no range';
  }
  if (rest.contains('{') || rest.contains('}')) {
    return 'holds a { or a } outside {floor} and {newest}';
  }
  return null;
}

/// [template] with every `{column}` replaced by [cell]'s field for it;
/// `{floor}` and `{newest}` stay for the range stage when [hasRange].
String _fillText(String template, Map<String, String> cell,
        {required bool hasRange}) =>
    template.replaceAllMapped(_placeholder, (Match hold) {
      final String name = hold.group(1)!;
      if (hasRange && (name == 'floor' || name == 'newest')) {
        return hold.group(0)!;
      }
      return cell[name]!;
    });

/// The placeholders [template] needs from a table, leaving out the range
/// templates when [hasRange].
Iterable<String> _needs(String template, {required bool hasRange}) =>
    _placeholder.allMatches(template).map((RegExpMatch h) => h.group(1)!).where(
        (String name) => !hasRange || (name != 'floor' && name != 'newest'));

Factor _fill(
  World world,
  Factor factor,
  TableText read,
  List<Problem> problems,
) {
  final TableSource table = factor.table!;
  final String at = 'worlds.${world.name}.factors.${factor.name}';
  final String path = table.file;
  final List<String> lines = read(path).split('\n');
  if (lines.every((String l) => l.trim().isEmpty)) {
    problems.add(
        Problem('bad-table', '$at.values_from.file: $path is empty'));
    return factor;
  }
  List<String>? columns;
  for (final String line in lines) {
    final RegExpMatch? found = _columnsLine.firstMatch(line.trim());
    if (found != null) {
      columns = found.group(1)!.trim().split(RegExp(r'\s+'));
      break;
    }
  }
  if (columns == null || columns.isEmpty) {
    problems.add(Problem('bad-table',
        '$at.values_from.file: $path has no "# columns:" line'));
    return factor;
  }
  final bool hasRange = factor.range != null;
  final Set<String> columnSet = columns.toSet();
  if (columnSet.length != columns.length) {
    problems.add(Problem(
        'bad-table', '$at.values_from.file: $path names one column twice'));
    return factor;
  }
  for (final String mapped in <String>[
    table.value,
    if (table.classColumn != null) table.classColumn!,
    if (table.walks != null) table.walks!,
    if (table.title != null) ..._needs(table.title!, hasRange: hasRange),
    for (final String text in table.keys.values)
      ..._needs(text, hasRange: hasRange),
  ]) {
    if (!columnSet.contains(mapped)) {
      problems.add(Problem('bad-table',
          '$at.values_from.file: $path names no column "$mapped"'));
      return factor;
    }
  }

  final int runnerColumn = columns.indexOf('runner');
  final List<FactorValue> values = <FactorValue>[];
  final Set<String> seen = <String>{};
  final Map<String, List<int>> walkLines = <String, List<int>>{};
  final int start = problems.length;
  int lineOf = 0;
  for (final String line in lines) {
    lineOf++;
    if (line.trim().isEmpty || line.trim().startsWith('#')) {
      continue;
    }
    final List<String> fields = line.split('\t');
    if (fields.length != columns.length) {
      problems.add(Problem('bad-table',
          '$at.values_from.file: $path line $lineOf has ${fields.length} fields, the header names ${columns.length}'));
      continue;
    }
    final Map<String, String> cell = <String, String>{
      for (int i = 0; i < columns.length; i++) columns[i]: fields[i],
    };
    final String name = cell[table.value]!;
    if (!_namePattern.hasMatch(name)) {
      problems.add(Problem('bad-table',
          '$at.values_from.file: $path line $lineOf: "$name" is not a name (letters, digits, . _ -, starting with a letter or digit)'));
      continue;
    }
    if (!seen.add(name)) {
      problems.add(Problem('bad-table',
          '$at.values_from.file: $path line $lineOf: the value "$name" is listed twice'));
      continue;
    }
    RowClass? valueClass;
    if (table.classColumn != null) {
      final String word = cell[table.classColumn!]!;
      if (word.trim().isNotEmpty) {
        valueClass = _classWord(word);
        if (word == rowClassName(RowClass.pairwise)) {
          problems.add(Problem('bad-table',
              '$at.values_from.file: $path line $lineOf: pairwise is not written in a table: a walk is pairwise already, and a line between the ends is computed'));
          continue;
        }
        if (valueClass == null) {
          problems.add(Problem('bad-table',
              '$at.values_from.file: $path line $lineOf: "$word" is not a class a table types; only base, or blank for the computed class'));
          continue;
        }
      }
    }
    final String? why = cell['why']?.trim();
    final String? tableWhy = why == null || why.isEmpty ? null : why;
    final String title = table.title == null
        ? name
        : _fillText(table.title!, cell, hasRange: hasRange);
    final String? labelRefusal =
        _refuse(title, templates: hasRange);
    if (labelRefusal != null) {
      problems.add(Problem('bad-table',
          '$at.values_from.file: $path line $lineOf: the title "$title" $labelRefusal'));
      continue;
    }
    final Map<String, String> keys = <String, String>{};
    String? refusal;
    for (final MapEntry<String, String> entry in table.keys.entries) {
      final String filled = _fillText(entry.value, cell, hasRange: hasRange);
      final String? why = _refuse(filled, templates: hasRange);
      if (why != null) {
        refusal = '${entry.key}: "$filled" $why';
        break;
      }
      keys[entry.key] = filled;
    }
    if (refusal != null) {
      problems.add(Problem('bad-table',
          '$at.values_from.file: $path line $lineOf: the row key $refusal'));
      continue;
    }
    final String? runner =
        runnerColumn < 0 ? null : fields[runnerColumn].trim();
    String? walk;
    if (table.walks != null) {
      walk = cell[table.walks]!.trim();
      if (walk.isEmpty) {
        problems.add(Problem('bad-table',
            '$at.values_from.file: $path line $lineOf: the value "$name" has an empty walk'));
        continue;
      }
      if (!_namePattern.hasMatch(walk)) {
        problems.add(Problem('bad-table',
            '$at.values_from.file: $path line $lineOf: the walk "$walk" is not a name (letters, digits, . _ -, starting with a letter or digit)'));
        continue;
      }
      walkLines.putIfAbsent(walk, () => <int>[]).add(lineOf);
    }
    values.add(FactorValue(
      name,
      title,
      keys,
      tableClass: valueClass,
      tableWhy: tableWhy,
      tableRunner: runner == null || runner.isEmpty ? null : runner,
      tableWalk: walk,
    ));
  }
  if (values.isEmpty) {
    if (problems.length == start) {
      problems.add(Problem('bad-table',
          '$at.values_from.file: $path holds no line of values'));
    }
    return factor;
  }
  for (final MapEntry<String, List<int>> entry in walkLines.entries) {
    final List<int> linesOf = entry.value;
    if (linesOf.last - linesOf.first + 1 != linesOf.length) {
      problems.add(Problem('walk-gap',
          '$at.values_from.file: $path the ${linesOf.length} lines of the walk "${entry.key}" are not adjacent in the table (the first sits at line ${linesOf.first}, the last at line ${linesOf.last})'));
    }
  }
  for (final String base in factor.bases) {
    if (!seen.contains(base)) {
      problems.add(Problem('bad-table',
          '$at.bases: "$base" is not a value of the factor'));
    }
  }
  if (factor.bases.isNotEmpty && !factor.bases.contains(values.first.name)) {
    problems.add(Problem('bad-table',
        '$at.bases: must hold the first value, "${values.first.name}"'));
  }
  return Factor(
    factor.name,
    values,
    factor.from,
    factor.arg,
    range: factor.range,
    bases: factor.bases,
    titleBase: factor.titleBase,
    table: table.walks == null
        ? table
        : _withWalkSeconds(at, table, read, problems) ?? table,
  );
}

/// [table] with the seconds one walked value may take, the sum of its
/// `walk_limits` as the script declares them; null, with a `walk-no-limits`
/// problem, when the walk names no limits or the script declares one of them
/// not at all. A walk row then takes its check's minutes alone and the
/// problem stops the gate.
TableSource? _withWalkSeconds(
  String at,
  TableSource table,
  TableText read,
  List<Problem> problems,
) {
  final WalkLimits? limits = table.walkLimits;
  if (limits == null) {
    problems.add(Problem('walk-no-limits',
        '$at.values_from: a walking factor names its limits as walk_limits'));
    return null;
  }
  final String script = read(limits.file);
  int total = 0;
  bool complete = true;
  for (final String name in limits.each) {
    final int? seconds = scriptLimit(script, name);
    if (seconds == null) {
      problems.add(Problem('walk-no-limits',
          '$at.values_from.walk_limits: ${limits.file} declares no limit line for $name'));
      complete = false;
    } else {
      total += seconds;
    }
  }
  return complete ? table.withWalkSeconds(total) : null;
}
