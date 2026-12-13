/// The standard label of each runner key the tool knows, and the checks that
/// hold a model's runner labels to it.
library;

import 'names.dart';
import 'types.dart';

/// Runner key to the label every model uses for it, so one machine says its
/// name the same way in every row.
///
/// Two keys of one machine class share one label by design (the Ubuntu
/// versions are all ubuntu-x64, the Apple silicon images are all
/// macos-arm64); a label two keys do not share here is a mistake in a model.
/// A key outside this table needs a `label` of its own.
const Map<String, String> runnerLabels = <String, String>{
  'ubuntu-24.04': 'ubuntu-x64',
  'ubuntu-24.04-arm': 'ubuntu-arm64',
  'macos-15': 'macos-arm64',
  'macos-26': 'macos-arm64',
  'windows-2025-vs2026': 'windows-x64',
  'ubuntu-26.04': 'ubuntu-x64',
};

/// The standard label of the runner key [key], or null when the table does
/// not know it.
String? standardRunnerLabel(String key) => runnerLabels[key];

/// One `runner-label` problem for each runner of [model] whose label is not
/// the table's for its key, and one `duplicate-runner-label` for each label
/// two of its runners share outside the table's own sharing.
List<Problem> checkRunnerLabels(Model model) {
  final List<Problem> problems = <Problem>[];
  for (final MapEntry<String, Runner> entry in model.runners.entries) {
    final String? standard = runnerLabels[entry.key];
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
    if (entry.value.every((String key) => runnerLabels[key] == entry.key)) {
      continue;
    }
    problems.add(Problem('duplicate-runner-label',
        '${entry.value.map((String key) => 'runners.$key').join(' and ')}: both label "${entry.key}"; a label names one runner'));
  }
  return problems;
}
