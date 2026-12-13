/// The standard label of each runner key a tool knows, read from a data file
/// beside it, and the checks that hold a model's runner labels to it. The
/// table of machines is data, not code: this file names no machine.
library;

import 'dart:io';

import 'names.dart';
import 'types.dart';

/// The path of the runner-label data file: `data/runner_labels.txt` beside
/// the tool package, found from this file's own place.
final String runnerLabelsPath =
    '${File.fromUri(Platform.script).parent.parent.path}/data/runner_labels.txt';

/// The runner-label table read from the data file at [path], default
/// [runnerLabelsPath]: `<key><TAB><label>` lines, blank lines and lines that
/// start with `#` skipped. A file that is not there, or a line that is not
/// key and label, is a [FormatException] naming the place.
Map<String, String> readRunnerLabels([String? path]) {
  final String file = path ?? runnerLabelsPath;
  final File source = File(file);
  if (!source.existsSync()) {
    throw FormatException('runner_labels: $file does not exist');
  }
  final Map<String, String> labels = <String, String>{};
  final List<String> lines = source.readAsLinesSync();
  for (int i = 0; i < lines.length; i++) {
    final String line = lines[i];
    if (line.trim().isEmpty || line.trim().startsWith('#')) {
      continue;
    }
    final List<String> parts = line.split('\t');
    if (parts.length != 2 ||
        parts[0].trim().isEmpty ||
        parts[1].trim().isEmpty) {
      throw FormatException(
          'runner_labels:$file:${i + 1}: wants `<key><TAB><label>`, found the line: $line');
    }
    labels[parts[0].trim()] = parts[1].trim();
  }
  return labels;
}

/// One `runner-label` problem for each runner of [model] whose label is not
/// the [labels] table's for its key, and one `duplicate-runner-label` for
/// each label two of its runners share outside the table's own sharing.
List<Problem> checkRunnerLabels(Model model, Map<String, String> labels) {
  final List<Problem> problems = <Problem>[];
  for (final MapEntry<String, Runner> entry in model.runners.entries) {
    final String? standard = labels[entry.key];
    if (standard != null && entry.value.label != standard) {
      problems.add(Problem('runner-label',
          'runners.${entry.key}.label: "${entry.value.label}" is not the standard label "$standard"'));
    }
    labelProblem(problems, 'bad-label', 'runners.${entry.key}.label',
        entry.value.label);
  }
  final Map<String, List<String>> keysByLabel = <String, List<String>>{};
  for (final MapEntry<String, Runner> entry in model.runners.entries) {
    keysByLabel.putIfAbsent(entry.value.label, () => <String>[]).add(entry.key);
  }
  for (final MapEntry<String, List<String>> entry in keysByLabel.entries) {
    if (entry.value.length < 2) {
      continue;
    }
    // The table shares a label on purpose between the images of one machine
    // class; every other pair of runners with one label is a mistake.
    if (entry.value.every((String key) => labels[key] == entry.key)) {
      continue;
    }
    problems.add(Problem('duplicate-runner-label',
        '${entry.value.map((String key) => 'runners.$key').join(' and ')}: both label "${entry.key}"; a label names one runner'));
  }
  return problems;
}
