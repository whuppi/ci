/// Checks the words a row name is built from, and the names they yield.
///
/// A row name is `<kind>: <title> (<runner label>)<mark>`: a kind, a title
/// made of labels, one runner label, and a class mark. The checks here keep
/// every piece of that formula free of the formula's own characters, one
/// label per thing it names, and the whole name short enough to read in a
/// job list.
library;

import 'types.dart';

/// A kind starts a row name and the workflow lint of this repository sorts jobs
/// by it: lower-case letters, digits and hyphens.
final RegExp _kindPattern = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');

/// The characters a label may not hold, because the row-name formula gives
/// each one its own meaning.
const List<String> _formulaMarks = <String>['(', ')', '[', ']', ': '];

/// One `long-name` problem for each row name of [rows] past this length.
const int _nameLimit = 100;

/// Adds one `bad-label` problem for [at] when [text] is not a usable label:
/// empty, padded with spaces, or holding a character of the row-name formula.
void labelProblem(List<Problem> problems, String kind, String at, String text) {
  final bool bad = text.isEmpty ||
      text != text.trim() ||
      _formulaMarks.any((String mark) => text.contains(mark));
  if (bad) {
    problems.add(Problem(kind,
        '$at: "$text" is not a usable label (empty, padded with spaces, or holding (, ), [, ] or ": ")'));
  }
}

/// The problems of the names [model] writes and the row names [rows] derived:
/// `bad-label` for each unusable check, value or runner label, `bad-kind` for
/// each kind that is not lower-case letters, digits and hyphens,
/// `duplicate-value-label` for two values of one factor with one label, and
/// `long-name` for each row name over 100 characters.
List<Problem> checkNames(Model model, List<RunRow> rows) {
  final List<Problem> problems = <Problem>[];
  for (final Check check in model.checks.values) {
    if (check.isLocal) {
      continue;
    }
    labelProblem(
        problems, 'bad-label', 'checks.${check.name}.label', check.label);
    if (!_kindPattern.hasMatch(check.kind)) {
      problems.add(Problem('bad-kind',
          'checks.${check.name}.kind: "${check.kind}" is not a kind (lower-case letters, digits and hyphens)'));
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
        labelProblem(problems, 'bad-label', '$at.label', value.label);
        final String? was = first[value.label];
        if (was != null) {
          problems.add(Problem('duplicate-value-label',
              '$at.label: the values "$was" and "${value.name}" both label "${value.label}"'));
        } else {
          first[value.label] = value.name;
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
