/// Checks the words a row name is built from, and the names they yield.
///
/// A row name is `<group>: <title> (<runner title>)<mark>`: a group, a title
/// made of labels, one runner title, and a class mark. The checks here keep
/// every piece of that formula free of the formula's own characters, one
/// title per thing it names, and the whole name short enough to read in a
/// job list.
library;

import 'types.dart';

/// A group starts a row name and the workflow lint of this repository sorts jobs
/// by it: lower-case letters, digits and hyphens.
final RegExp _groupPattern = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');

/// The characters a title may not hold, because the row-name formula gives
/// each one its own meaning.
const List<String> _formulaMarks = <String>['(', ')', '[', ']', ': '];

/// One `long-name` problem for each row name of [rows] past this length.
const int _nameLimit = 100;

/// Adds one `bad-title` problem for [at] when [text] is not a usable title:
/// empty, padded with spaces, or holding a character of the row-name formula.
void labelProblem(List<Problem> problems, String kind, String at, String text) {
  final bool bad = text.isEmpty ||
      text != text.trim() ||
      _formulaMarks.any((String mark) => text.contains(mark));
  if (bad) {
    problems.add(Problem(kind,
        '$at: "$text" is not a usable title (empty, padded with spaces, or holding (, ), [, ] or ": ")'));
  }
}

/// The problems of the names [model] writes and the row names [rows] derived:
/// `bad-title` for each unusable check, value or runner title, `bad-group` for
/// each group that is not lower-case letters, digits and hyphens,
/// `duplicate-value-title` for two values of one factor with one title, and
/// `long-name` for each row name over 100 characters.
List<Problem> checkNames(Model model, List<RunRow> rows) {
  final List<Problem> problems = <Problem>[];
  for (final Check check in model.checks.values) {
    if (check.isLocal) {
      continue;
    }
    labelProblem(
        problems, 'bad-title', 'checks.${check.name}.title', check.title);
    if (!_groupPattern.hasMatch(check.group)) {
      problems.add(Problem('bad-group',
          'checks.${check.name}.group: "${check.group}" is not a group (lower-case letters, digits and hyphens)'));
    }
  }
  for (final World world in model.worlds) {
    for (final Factor factor in world.factors) {
      if (factor.from == FactorSource.check) {
        continue;
      }
      final Map<String, String> first = <String, String>{};
      for (final FactorValue value in factor.values) {
        final String at =
            'worlds.${world.name}.factors.${factor.name}.values.${value.name}';
        labelProblem(problems, 'bad-title', '$at.title', value.title);
        final String? was = first[value.title];
        if (was != null) {
          problems.add(Problem('duplicate-value-title',
              '$at.title: the values "$was" and "${value.name}" both title "${value.title}"'));
        } else {
          first[value.title] = value.name;
        }
      }
    }
  }
  for (final RunRow row in rows) {
    if (row.name.length > _nameLimit) {
      problems.add(Problem('long-name',
          'row ${row.cells.join(',')} on ${row.runner}: the name "${row.name}" is ${row.name.length} characters, over $_nameLimit'));
    }
  }
  return problems;
}
