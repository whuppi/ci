/// The types the support gate passes between its stages.
library;

/// Where a factor's value comes from for a CI row.
sealed class Binding {
  /// Creates a binding.
  const Binding();
}

/// The value is a property of the row's runner.
final class MachineBinding extends Binding {
  /// Creates a machine binding.
  const MachineBinding();
}

/// The value is the argument [name] of the row's `args`.
final class ArgBinding extends Binding {
  /// Creates an argument binding.
  const ArgBinding(this.name);

  /// The argument name.
  final String name;
}

/// The value is the row's own key [key].
final class RowBinding extends Binding {
  /// Creates a row-key binding.
  const RowBinding(this.key);

  /// The key of the matrix row.
  final String key;
}

/// One axis of a world; its first value is the base choice.
class Factor {
  /// Creates a factor.
  const Factor(this.name, this.values, this.from);

  /// The factor's name.
  final String name;

  /// The values, the first being the base choice.
  final List<String> values;

  /// Where a row's value for this factor comes from.
  final Binding from;
}

/// A set of cells: every factor named in [at] has one of the listed values.
class Region {
  /// Creates a region.
  const Region(this.at);

  /// Factor name to the values that belong to the region.
  final Map<String, Set<String>> at;

  /// Whether [cell] lies in this region.
  bool holds(Cell cell) {
    for (final MapEntry<String, Set<String>> entry in at.entries) {
      if (!entry.value.contains(cell.value(entry.key))) {
        return false;
      }
    }
    return true;
  }
}

/// A region that cannot exist, with the reason.
class Never {
  /// Creates a never rule.
  const Never(this.at, this.why);

  /// The cells that cannot exist.
  final Region at;

  /// The reason they cannot.
  final String why;
}

/// How a cell is shown to be supported.
enum Proof {
  /// A CI row sits on the cell.
  run,

  /// Every counted value pair of the cell is run elsewhere.
  covered,

  /// A written argument stands in for a run.
  argued,

  /// The part that decides is tested upstream.
  upstream,

  /// Not proven yet; a roadmap item says so.
  todo,

  /// The cell cannot exist.
  impossible,
}

/// A hand-written verdict for a region.
class Rule {
  /// Creates a rule.
  const Rule(this.at, this.proof, this.why, this.by, this.roadmap);

  /// The cells the rule judges.
  final Region at;

  /// The verdict it gives.
  final Proof proof;

  /// The reason.
  final String why;

  /// Factor values replaced to find the cell this verdict rests on; empty
  /// when absent.
  final Map<String, String> by;

  /// The roadmap text that names the missing work, for a `todo` rule.
  final String? roadmap;
}

/// Two factors that do not interact, so their pairs need no run.
class Independent {
  /// Creates an independence claim.
  const Independent(this.factors, this.why);

  /// Exactly two factor names.
  final Set<String> factors;

  /// The reason.
  final String why;
}

/// One space of combinations: its factors, exclusions and verdicts.
class World {
  /// Creates a world.
  const World(
    this.name,
    this.runs,
    this.factors,
    this.never,
    this.independent,
    this.groups,
    this.rules,
  );

  /// The world's name.
  final String name;

  /// The `make` targets whose CI rows belong to this world.
  final List<String> runs;

  /// The factors, in file order.
  final List<Factor> factors;

  /// What cannot exist.
  final List<Never> never;

  /// Factor pairs that need no joint run.
  final List<Independent> independent;

  /// Sets of factors whose every occurring combination must be run.
  final List<Set<String>> groups;

  /// The hand-written verdicts, in priority order.
  final List<Rule> rules;
}

/// A whole support model.
class Model {
  /// Creates a model.
  const Model(this.machines, this.worlds, this.roadmap);

  /// Runner label to its factor values.
  final Map<String, Map<String, String>> machines;

  /// The worlds, in file order.
  final List<World> worlds;

  /// The path of the roadmap file, when the model names one.
  final String? roadmap;
}

/// One combination of factor values in a world.
class Cell {
  /// Creates a cell; [values] follow the world's factor order.
  const Cell(this.world, this.values);

  /// The world the cell belongs to.
  final World world;

  /// One value per factor, in factor order.
  final List<String> values;

  /// `<world name>/<values joined by '/'>`.
  String get id => '${world.name}/${values.join('/')}';

  /// The cell's value for the factor [factor].
  String value(String factor) {
    for (int i = 0; i < world.factors.length; i++) {
      if (world.factors[i].name == factor) {
        return values[i];
      }
    }
    throw ArgumentError.value(factor, 'factor', 'not in world ${world.name}');
  }

  @override
  bool operator ==(Object other) => other is Cell && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// One CI matrix row.
class Row {
  /// Creates a row.
  const Row(this.name, this.runner, this.make, this.args, this.keys);

  /// The row's name.
  final String name;

  /// The runner label.
  final String runner;

  /// The make target it runs.
  final String make;

  /// The `NAME=value` pairs of its `args`.
  final Map<String, String> args;

  /// Every other key of the row, as text.
  final Map<String, String> keys;
}

/// A finding that fails the gate.
class Problem {
  /// Creates a problem.
  const Problem(this.kind, this.message);

  /// The kind, such as `no-verdict`.
  final String kind;

  /// What is wrong.
  final String message;
}

/// The result of putting rows on cells.
class Placement {
  /// Creates a placement.
  const Placement(this.rowsByCellId, this.problems);

  /// Cell id to the names of the rows on it, in file order.
  final Map<String, List<String>> rowsByCellId;

  /// What went wrong while placing.
  final List<Problem> problems;
}

/// The verdict of one cell; a null [proof] means no verdict.
class Verdict {
  /// Creates a verdict.
  const Verdict(this.cell, this.proof, this.rule, this.rows, this.by);

  /// The cell judged.
  final Cell cell;

  /// The proof, or null when nothing judges the cell.
  final Proof? proof;

  /// The index of the matching rule, when a rule judged it.
  final int? rule;

  /// The names of the rows on the cell.
  final List<String> rows;

  /// The id of the cell a rule's `by` points at.
  final String? by;
}

/// Everything the gate found about one world.
class WorldReport {
  /// Creates a report.
  const WorldReport(this.world, this.combinations, this.verdicts, this.problems);

  /// The world reported.
  final World world;

  /// The size of the full product.
  final int combinations;

  /// One verdict per existing cell, in order.
  final List<Verdict> verdicts;

  /// Every problem found.
  final List<Problem> problems;
}
