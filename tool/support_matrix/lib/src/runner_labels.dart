/// The checks that hold a model's runner titles to the standard title the
/// tool's places file gives each runner key it knows.
library;

import 'names.dart';
import 'types.dart';

/// One `runner-title` problem for each runner of [model] whose title is not
/// the [labels] table's for its key, and one `duplicate-runner-title` for
/// each title two of its runners share outside the table's own sharing.
List<Problem> checkRunnerLabels(Model model, Map<String, String> labels) {
  final List<Problem> problems = <Problem>[];
  for (final MapEntry<String, Runner> entry in model.runners.entries) {
    final String? standard = labels[entry.key];
    if (standard != null && entry.value.title != standard) {
      problems.add(Problem('runner-title',
          'runners.${entry.key}.title: "${entry.value.title}" is not the standard title "$standard"'));
    }
    labelProblem(problems, 'bad-title', 'runners.${entry.key}.title',
        entry.value.title);
  }
  final Map<String, List<String>> keysByLabel = <String, List<String>>{};
  for (final MapEntry<String, Runner> entry in model.runners.entries) {
    keysByLabel.putIfAbsent(entry.value.title, () => <String>[]).add(entry.key);
  }
  for (final MapEntry<String, List<String>> entry in keysByLabel.entries) {
    if (entry.value.length < 2) {
      continue;
    }
    // The table shares a title on purpose between the images of one machine
    // class; every other pair of runners with one title is a mistake.
    if (entry.value.every((String key) => labels[key] == entry.key)) {
      continue;
    }
    problems.add(Problem('duplicate-runner-title',
        '${entry.value.map((String key) => 'runners.$key').join(' and ')}: both title "${entry.key}"; a title names one runner'));
  }
  return problems;
}
