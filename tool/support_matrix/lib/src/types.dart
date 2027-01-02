/// The types the support gate passes between its stages.
library;

import 'hardware.dart';

import 'places.dart';

/// A machine a CI row runs on.
class Runner {
  /// Creates a runner.
  const Runner(this.title, this.at,
      [this.versions = const <String, String>{},
      this.scarce,
      this.ceiling,
      this.slowdown]);

  /// The short name used in row names.
  final String title;

  /// Factor name to the value this runner has for it.
  final Map<String, String> at;

  /// Range name to the dotted version number this runner has in it.
  final Map<String, String> versions;

  /// Why the machines of this runner are scarce, with its source, when the
  /// model says so; null leaves the runner plentiful. A scarce runner walks
  /// its table values in walks and runs its rows one machine at a time.
  final String? scarce;

  /// The longest job in minutes this runner takes; null for the hosted
  /// runners' 360.
  final int? ceiling;

  /// How many times slower than a desk this machine may be; null when the
  /// model states none.
  final int? slowdown;
}

/// The machine a row may run on instead of its label, and what the row is
/// there: its limit and its `make` arguments.
class VirtualMac {
  /// Creates one.
  const VirtualMac(this.machine, this.host, this.timeoutMinutes, this.args,
      {this.secret = false});

  /// Whether the machine needs the image key.
  final bool secret;

  /// The machine's name in the tool's places file.
  final String machine;

  /// The label the machine boots on: what the plan answers for the row's pair
  /// exactly when the run uses the machine.
  final String host;

  /// The row's limit in minutes when it runs in the machine.
  final int timeoutMinutes;

  /// The row's `NAME=value` pairs there; a `SLOWDOWN` is multiplied by the
  /// machine's.
  final List<String> args;
}

/// What decides whether a proof passes, and so what a person does when it is
/// red for a good reason.
enum ProofKind {
  /// The package's own toolchain accepts it: analyse, compile, link, package.
  build,

  /// The product's own code runs and assertions decide.
  test,

  /// A rule of ours read against files, without running the product.
  lint,

  /// Two things of ours say the same, one side written by a writer.
  sync,

  /// A measured cost compared with a reference number.
  budget,

  /// A pinned program or data set that takes no part in the build decides.
  outside,
}

/// What a proof examines.
enum Subject {
  /// Tracked files as text.
  source,

  /// The built thing, running.
  product,

  /// A file that ships: the pub archive, a release asset, an APK.
  artifact,

  /// A statement a reader relies on: a README, a changelog, a guide.
  doc,
}

/// One thing a check proves: one pass or fail, one name.
class Proof {
  /// Creates a proof.
  const Proof(this.name,
      {this.kind, this.subject, this.data = const <String>[], this.write});

  /// The proof's name; the check's name when the check is one proof.
  final String name;

  /// What decides it; null when the model states none, which is `no-kind`.
  final ProofKind? kind;

  /// What it examines; null when the model states none, which is `no-kind`.
  final Subject? subject;

  /// The tracked files that are its data.
  final List<String> data;

  /// The make target that writes the side a sync or budget proof compares with.
  final String? write;
}

/// A `make` target the gate knows about.
class Check {
  /// Creates a check.
  const Check({
    required this.name,
    required this.local,
    required this.group,
    required this.title,
    required this.timeoutMinutes,
    required this.world,
    required this.at,
    required this.keys,
    required this.notInCheck,
    this.proofs = const <Proof>[],
    this.innerLimitSeconds,
    this.hung,
    this.permissions = const <String, String>{},
    this.permissionsWhy,
    this.onForks = false,
    this.noVirtualMac,
    this.virtualMacMinutes,
    this.alsoIn = const <String>[],
    this.onlyIn = const <String>[],
    this.hardware,
    this.roadmap,
  });

  /// The roadmap text that names the missing work behind [noVirtualMac].
  final String? roadmap;

  /// The workflows, by file name, that the check's rows are written into beside
  /// the checks (`also_in`); empty for none.
  final List<String> alsoIn;

  /// The workflows, by file name, that the check's rows are written into in
  /// place of the checks (`only_in`); empty for none.
  final List<String> onlyIn;

  /// What every row of the check asks of its processor (`hardware`).
  final Hardware? hardware;

  /// Why the check's rows never run in a virtual Mac in place of their
  /// label (`no_virtual_mac`); null for a check whose rows may.
  final String? noVirtualMac;

  /// The limit in minutes of the check's rows in a machine, in place of the
  /// computed one; null for the computed one.
  final int? virtualMacMinutes;

  /// Whether the check's rows run on a pull request from a fork although their
  /// grant writes: GitHub lowers a fork's token to read, and the capabilities
  /// that save with it skip the save there.
  final bool onForks;

  /// The GITHUB_TOKEN scopes the check's rows need, scope to `read` or
  /// `write`; empty means the default `contents: read`.
  final Map<String, String> permissions;

  /// Why the check's rows need [permissions], written beside them in the
  /// workflow; required when [permissions] is stated, null otherwise.
  final String? permissionsWhy;

  /// The `make` target.
  final String name;

  /// What the check proves, one entry or one per `proves:` line.
  final List<Proof> proofs;

  /// The longest single wait the target's own guards allow, in seconds at a
  /// desk; null when the check states none.
  final int? innerLimitSeconds;

  /// The make target that names what never finished, run once after the
  /// row's target was ended at its limit; null when the check states none.
  final String? hung;

  /// Why the check cannot run in CI, or null when it can.
  final String? local;

  /// The group that starts a row's name; empty for a local check.
  final String group;

  /// The title in row names; empty for a local check.
  final String title;

  /// The CI timeout_minutes in minutes, the outside-the-walk minutes for a walking
  /// check; 0 for a local check, which has no job.
  final int timeoutMinutes;

  /// The world whose cells the check's rows sit on, when it has one.
  final String? world;

  /// Factor name to the one value the check runs at; empty when it runs
  /// everywhere in its world.
  final Map<String, String> at;

  /// The row keys the check needs, as text.
  final Map<String, String> keys;

  /// Why `make check` leaves the check out, or null when it is in.
  final String? notInCheck;

  /// Whether the check runs on a developer's own machine only.
  bool get isLocal => local != null;
}

/// One value of a factor, with its title and the row keys it needs.
class FactorValue {
  /// Creates a value.
  const FactorValue(
    this.name,
    this.title,
    this.keys, {
    this.keysBy,
    this.keysOf = const <String, Map<String, String>>{},
    this.tableClass,
    this.tableWhy,
    this.tableRunner,
    this.tableWalk,
    this.slowdown,
    this.hardware,
  });

  /// What a row on this value asks of its processor (`hardware`); for a value
  /// that comes from the runner, what makes it found by the draw.
  final Hardware? hardware;

  /// How many times slower than a desk this value makes a row; null when the
  /// value states none.
  final int? slowdown;

  /// The value's name.
  final String name;

  /// The text for it in row names.
  final String title;

  /// The row keys a row on this value needs, as text; empty when
  /// [keysBy] picks them.
  final Map<String, String> keys;

  /// The factor whose value picks the keys, when one does.
  final String? keysBy;

  /// Value of [keysBy] to the row keys a row needs.
  final Map<String, Map<String, String>> keysOf;

  /// The row class the table's class column gives this value, when a table
  /// factor read one. It may only make the row commoner than the table's
  /// computed class, and then [tableWhy] says why.
  final RowClass? tableClass;

  /// The text of the table's `why` column for this value: the reason a typed
  /// [tableClass] is commoner than the computed one.
  final String? tableWhy;

  /// The runner key the table's runner column limits this value to, when it
  /// names one; null leaves the value open to every runner.
  final String? tableRunner;

  /// The text of the table's walk column for this value, when the model names
  /// a walk column; the table loader fills it, and one walk shares one row.
  final String? tableWalk;

  /// The row keys a row on this value needs, where [valueOf] gives the
  /// row's value for a factor name.
  Map<String, String> keysFor(String Function(String factor) valueOf) {
    final String? by = keysBy;
    return by == null ? keys : keysOf[valueOf(by)]!;
  }
}

/// Where a factor's values come from.
enum FactorSource {
  /// The value is a property of the row's runner.
  runner,

  /// The values are the names of the checks that belong to the world.
  check,

  /// The value is a choice of the row, possibly passed as a make argument.
  free,
}

/// The range a factor's `floor` and `newest` resolve in: one named range, or
/// one range per value of another factor of the world.
class FactorRange {
  /// Creates a range that is the same for every cell.
  const FactorRange.named(String this.name)
      : by = null,
        of = const <String, String>{};

  /// Creates a range chosen by the value the cell has for the factor [by].
  const FactorRange.chosen(String this.by, this.of) : name = null;

  /// The range name, when the range is the same for every cell.
  final String? name;

  /// The factor whose value picks the range, when one does.
  final String? by;

  /// Value of [by] to the range name.
  final Map<String, String> of;
}

/// What a factor reads from a table file in place of listed values.
class TableSource {
  /// Creates a table mapping: [value] is the column of value names, [title]
  /// the title text with `{column}` placeholders (the value's name when
  /// absent), [classColumn] the column of row classes and [keys]
  /// row key texts with `{column}` placeholders. [walks] is the column a
  /// scarce runner walks in walks, [walkTitle] the row title of a walk,
  /// [each] the reason one value is one row even on a scarce runner, and
  /// [walkWhy] the reason a walk forms on a runner the model does not
  /// mark scarce.
  const TableSource(this.file, this.value,
      {this.title,
      this.classColumn,
      this.keys = const <String, String>{},
      this.walks,
      this.walkTitle,
      this.each,
      this.walkWhy,
      this.walkLimits,
      this.walkSeconds});

  /// The path of the table file.
  final String file;

  /// The column whose text names each value.
  final String value;

  /// The title text, or null to use the value's name.
  final String? title;

  /// The column whose text is each value's row class, when the table gives one.
  final String? classColumn;

  /// Row key to its text with `{column}` placeholders.
  final Map<String, String> keys;

  /// The column whose distinct values name the walks a scarce runner runs,
  /// one row per walk; null when the factor lists no walks.
  final String? walks;

  /// The title a walk row carries, text holding `{<walks>}`.
  final String? walkTitle;

  /// The written reason one value of this table is one row of its own even
  /// on a scarce runner; null when the model walks or the runner is plentiful.
  final String? each;

  /// The written reason a walk forms on a runner the model does not mark
  /// scarce; null when none.
  final String? walkWhy;

  /// Where a walking factor's limits are declared; null for a table that
  /// does not walk or names none.
  final WalkLimits? walkLimits;

  /// The seconds one walked value may take, the sum of its [walkLimits]
  /// read from the script; null until the table is read.
  final int? walkSeconds;

  /// This table with its walked seconds set to [seconds].
  TableSource withWalkSeconds(int seconds) => TableSource(
        file,
        value,
        title: title,
        classColumn: classColumn,
        keys: keys,
        walks: walks,
        walkTitle: walkTitle,
        each: each,
        walkWhy: walkWhy,
        walkLimits: walkLimits,
        walkSeconds: seconds,
      );
}

/// The script and the names of the limits a walk's values run under: each
/// name is declared once in the script's block of limit lines.
class WalkLimits {
  /// Creates the limits of a walk.
  const WalkLimits(this.file, this.each);

  /// The path of the script that declares the limits.
  final String file;

  /// The names of the limit variables one walked value runs under.
  final List<String> each;
}

/// One axis of a world; its first value is the base choice.
class Factor {
  /// Creates a factor.
  const Factor(this.name, this.values, this.from, this.arg,
      {this.range,
      this.listed,
      this.bases = const <String>{},
      this.titleBase = false,
      this.table,
      this.staged = false});

  /// The factor's name.
  final String name;

  /// The values, the first being the base choice.
  final List<FactorValue> values;

  /// Where a row's value for this factor comes from.
  final FactorSource from;

  /// The make argument the value is passed in, when it is one.
  final String? arg;

  /// The range `{floor}` and `{newest}` resolve in, when the factor has one.
  final FactorRange? range;

  /// The flutter card whose architectures list this factor's values, chosen
  /// by another factor; a value the card does not list fails `by-unlisted`.
  final FactorRange? listed;

  /// The values that are each a base choice of their own, when the model
  /// names more than the first; empty means the first value alone.
  final Set<String> bases;

  /// Whether the base value's title stands in row names too; a factor that
  /// [table] names values on its own without this key.
  final bool titleBase;

  /// The table the values come from, when the model reads one; the table
  /// loader fills the values before any other stage sees the model.
  final TableSource? table;

  /// Whether the factor is a stage: one row per value, in the listed order, each
  /// on a fresh machine, and a row waits for the row of the value before it.
  final bool staged;

  /// Whether the factor comes from the runner and the draw finds one of its
  /// values, so no label's `at` states them: a value carries `hardware`.
  bool get found => from == FactorSource.runner && values.any((FactorValue v) => v.hardware != null);

  /// Whether every row names this factor's value in its title.
  bool get namesValues => titleBase || table != null || staged;

  /// Whether [value] is a base choice of this factor.
  bool isBase(String value) =>
      bases.isEmpty ? value == values.first.name : bases.contains(value);

  /// The names of the values, in order.
  List<String> get valueNames =>
      <String>[for (final FactorValue v in values) v.name];

  /// The value named [name].
  FactorValue valueNamed(String name) =>
      values.firstWhere((FactorValue v) => v.name == name);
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
  const Never(this.at, this.why, {this.derived = false});

  /// The cells that cannot exist.
  final Region at;

  /// The reason they cannot.
  final String why;

  /// Whether the model derived the rule from a check's `at` instead of the
  /// file stating it.
  final bool derived;
}

/// How a cell is shown to be supported.
enum Verdict {
  /// A CI row sits on the cell.
  tested,

  /// Every counted value pair of the cell is run elsewhere.
  covered,

  /// A written argument stands in for a run.
  argued,

  /// The part that decides is tested upstream.
  upstream,

  /// Not proven yet; a roadmap item says so.
  todo,

  /// The cell exists and cannot be tested.
  untestable,
}

/// A hand-written slowdown for a region: the first rule whose region holds
/// for a row's cell multiplies its slowdown into the row's.
class SlowdownRule {
  /// Creates a slowdown rule.
  const SlowdownRule(this.at, this.slowdown);

  /// The cells the rule applies to.
  final Region at;

  /// How many times slower than the rest of the model these cells are.
  final int slowdown;
}

/// A hand-written verdict for a region.
class Rule {
  /// Creates a rule.
  const Rule(this.at, this.verdict, this.why, this.restsOn, this.roadmap);

  /// The cells the rule judges.
  final Region at;

  /// The verdict it gives.
  final Verdict verdict;

  /// The reason.
  final String why;

  /// Factor values replaced to find the cell this verdict rests on; empty
  /// when absent.
  final Map<String, String> restsOn;

  /// The roadmap text that names the missing work, for a `todo` rule.
  final String? roadmap;
}

/// The table of the files a package's build ships: one line per file, read
/// from [file] (its `# columns:` line names the columns). The line of a cell is
/// the one whose columns in [at] equal the cell's values; its [value] column
/// names the file.
class ArtifactSource {
  /// Creates an artifact source.
  const ArtifactSource(this.file, this.value, this.at);

  /// The path of the table, read from the folder the tool runs in.
  final String file;

  /// The column that names the file a line ships.
  final String value;

  /// The table column each factor of the world is read from.
  final Map<String, String> at;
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
    this.factors,
    this.never,
    this.independent,
    this.allCombinations,
    this.rules,
    this.view, {
    this.artifacts,
    this.slowdowns = const <SlowdownRule>[],
  });

  /// The written slowdown rules, in priority order.
  final List<SlowdownRule> slowdowns;

  /// Where the file of the compiled artifacts is read, when the world has one.
  final ArtifactSource? artifacts;

  /// The world's name.
  final String name;

  /// The factors, in file order.
  final List<Factor> factors;

  /// What cannot exist, the narrowing of the checks' `at` included.
  final List<Never> never;

  /// Factor pairs that need no joint run.
  final List<Independent> independent;

  /// Sets of factors whose every occurring combination must be run.
  final List<Set<String>> allCombinations;

  /// The hand-written verdicts, in priority order.
  final List<Rule> rules;

  /// The names of the factors whose value combinations are the rows of the
  /// world's grids in the generated document; empty when the model has no
  /// document and the world names none.
  final List<String> view;

  /// The factor whose values are the world's checks.
  Factor get checkFactor =>
      factors.firstWhere((Factor f) => f.from == FactorSource.check);
}

/// The minutes a row's job runs on top of the row's `timeout_minutes`: what the
/// steps after a hung target have to report it with. The row's own limit is the
/// target's and does not change. It is a judgment: on a quiet hosted Mac ending
/// the target, uploading the test results and the post steps took 12 seconds; on
/// a loaded one they are unmeasured, and a job that hung there left no log. It
/// also covers the 25 seconds of a job before setup starts the row's clock.
const int reportMinutes = 4;

/// A row the model asks for: a cell, the runner it runs on and its timeout_minutes.
/// Its class is computed; a table's class column is the only typed class.
class RowSpec {
  /// Creates a row spec.
  const RowSpec(this.cell, this.runner,
      [this.timeoutMinutes, this.virtualMacMinutes, this.noVirtualMac, this.roadmap, this.hardware]);

  /// What the row asks of its processor (`hardware`).
  final Hardware? hardware;

  /// The roadmap text that names the missing work behind [noVirtualMac].
  final String? roadmap;

  /// The same line for one cell of those it stands for.
  RowSpec withCell(String cell) => RowSpec(cell, runner, timeoutMinutes, virtualMacMinutes, noVirtualMac, roadmap, hardware);

  /// The row's limit in minutes in a machine, or null to take the check's.
  final int? virtualMacMinutes;

  /// Why the row never runs in a virtual Mac, as a check's `no_virtual_mac`
  /// says it for all its rows; null when the row states none.
  final String? noVirtualMac;

  /// The id of the cell the row sits on.
  final String cell;

  /// The key of the runner in the model's `runners`.
  final String runner;

  /// The timeout_minutes in minutes, or null to take the check's.
  final int? timeoutMinutes;
}

/// Where the numbers of a named range come from.
class RangeSource {
  /// Creates a range source: [flutter], the three stated parts, or neither
  /// for a computed range, which has [tracks] and perhaps a [floor] and its
  /// [why].
  const RangeSource({
    this.flutter,
    this.stated,
    this.arch,
    this.source,
    this.tracks,
    this.floor,
    this.why,
    this.engineOf,
    this.engine,
    this.engineVersion,
    this.needsFeatures = const <String>[],
    this.releases,
  });

  /// The system whose releases name this range's versions, for a range that tracks
  /// no system; see `releaseSystemOf`.
  final String? releases;

  /// The name of the computed range whose engine this range's browser runs,
  /// or null; the compat data must show it at the floor, or, for a stated
  /// range, [engine] and [engineVersion] must match its engine.
  final String? engineOf;

  /// The engine a stated range's browser runs at [source], or null.
  final String? engine;

  /// The version of [engine] that the stated range's browser release ships.
  final String? engineVersion;

  /// The compat keys a computed range's browser must have for the range's
  /// calls to run: each raises the range's floor, and no other range's.
  final List<String> needsFeatures;

  /// Whether the range's floor comes from its calls, not from a table.
  bool get computed => flutter == null && stated == null;

  /// The data the range's calls are checked against, as `bcd/<browser id>` or
  /// `native/<system id>`.
  final String? tracks;

  /// The floor of a computed range that raises what its calls need, as a
  /// dotted number.
  final String? floor;

  /// Why [floor] is above what the calls need.
  final String? why;

  /// The name of the card in Flutter's supported-platforms file.
  final String? flutter;

  /// The phrase a hand entry states.
  final String? stated;

  /// The architectures a hand entry states.
  final String? arch;

  /// The address a hand entry's phrase comes from.
  final String? source;
}

/// One line of the README's support table.
class Claim {
  /// Creates a claim.
  const Claim(this.target, this.range);

  /// What the line is about, such as `Tablets`.
  final String target;

  /// The name of the range that states its versions.
  final String range;
}

/// The link the README's support block ends with, to the document of the
/// release the README is published at.
class DocLink {
  /// Creates a link whose repository is [repository], or the pubspec's.
  const DocLink(this.repository);

  /// The `https://github.com/<owner>/<repo>` address, or null to read the
  /// pubspec's `repository:`.
  final String? repository;
}

/// The folders that may call outside the package.
class Seams {
  /// Creates the seams.
  const Seams({
    this.web = const <String>[],
    this.native = const <String>[],
    this.runsOn = const <RunsOn>[],
  });

  /// The folders that may call the browser.
  final List<String> web;

  /// The folders that may call the system.
  final List<String> native;

  /// The files of the native folders that run on fewer systems than the range
  /// tracks: a native call counts for the systems of the files that make it.
  final List<RunsOn> runsOn;

  /// Every seam folder.
  List<String> get all => <String>[...web, ...native];
}

/// A file pattern (a path, or a name with `*` in its last part) and the systems
/// the files it matches run on.
class RunsOn {
  /// Creates an entry.
  const RunsOn(this.files, this.systems);

  /// The path patterns, from the package root.
  final List<String> files;

  /// The ids the files run on, each a system a range tracks as `native/<id>`.
  final List<String> systems;
}

/// A call the compiled program makes that no scan of the seam folders sees,
/// named by its path in the compat data.
class ExtraCall {
  /// Creates a need.
  const ExtraCall(this.key, this.why);

  /// The compat data path, such as `javascript.builtins.Array.at`.
  final String key;

  /// What makes the compiled program call it.
  final String why;

  /// The call line the lock holds for the need.
  String get line => 'web need $key';
}

/// How a call newer than a floor is covered.
enum ExceptionHow {
  /// The code detects the missing feature and takes another path.
  detected,

  /// The call is left out of the minimum.
  ignored,
}

/// A statement that some calls may be newer than a floor, and why.
class CallException {
  /// Creates an exception.
  const CallException(this.calls, this.how, this.why, this.variant);

  /// The patterns: a data key without its `api.` start such as `<Interface>`
  /// or `<Interface>.<member>`, the full key of a need, or either with a
  /// trailing `.*`.
  final List<String> calls;

  /// How the code copes.
  final ExceptionHow how;

  /// The reason.
  final String why;

  /// The value of some world's factor that runs without the feature, for a
  /// detected call.
  final String? variant;

  /// Whether [key], a data key without its `api.` start, is covered.
  bool covers(String key) {
    for (final String pattern in calls) {
      if (pattern.endsWith('.*')) {
        final String owner = pattern.substring(0, pattern.length - 2);
        if (key == owner || key.startsWith('$owner.')) {
          return true;
        }
      } else if (key == pattern) {
        return true;
      }
    }
    return false;
  }
}

/// A whole support model.
class Model {
  /// Creates a model.
  const Model(
    this.runners,
    this.checks,
    this.worlds,
    this.rows,
    this.roadmap,
    this.generated, {
    this.lock,
    this.doc,
    this.docLink,
    this.probe,
    this.rowSteps,
    this.strangersSource = (folder: '.', prepare: ''),
    this.rowKeys,
    this.ranges = const <String, RangeSource>{},
    this.claims = const <Claim>[],
    this.seams,
    this.source = const <String>['lib'],
    this.names = const <String, String>{},
    this.exceptions = const <CallException>[],
    this.extraCalls = const <ExtraCall>[],
    this.unread,
    this.places = const Places(),
    this.virtualMacs = false,
  });

  /// The one switch of the virtual Macs: whether a run puts its rows in them.
  final bool virtualMacs;

  /// The labels and machines the tool knows.
  final Places places;

  /// The gitignore patterns naming the files no row reads, when the model
  /// names any.
  final List<String>? unread;

  /// What the compiled program calls that the seam folders do not show.
  final List<ExtraCall> extraCalls;

  /// The folders that may call outside the package, when the model says.
  final Seams? seams;

  /// The folders searched for imports of the outside world.
  final List<String> source;

  /// A name read as text to `builtin`, `<Interface>` or
  /// `<Interface>.<member>`.
  final Map<String, String> names;

  /// The calls allowed to be newer than a floor.
  final List<CallException> exceptions;

  /// Runner key to the runner, in file order.
  final Map<String, Runner> runners;

  /// Check name to the check, in file order.
  final Map<String, Check> checks;

  /// The worlds, in file order.
  final List<World> worlds;

  /// The rows, in file order.
  final List<RowSpec> rows;

  /// The path of the roadmap file, when the model names one.
  final String? roadmap;

  /// The files that carry generated blocks.
  final List<String> generated;

  /// The path of the lock file that holds the ranges' numbers; null when the
  /// model names none, which a model with ranges, seams or calls may not be.
  final String? lock;

  /// The path of the generated document, when the model names one.
  final String? doc;

  /// The link the README's support block ends with, when the model asks.
  final DocLink? docLink;

  /// The path of the generated probe file, when the model names one.
  final String? probe;

  /// The path of the YAML file of steps every rows job runs, written into each
  /// job unchanged; null when the model has no rows jobs to write.
  final String? rowSteps;

  /// Where a row of the strangers' workflow fetches the tree into, and the words
  /// it runs there after the fetch (`strangers_source`).
  final ({String folder, String prepare}) strangersSource;

  /// The path of the file that lists the row keys the row actions
  /// know, one per line, when the model names one.
  final String? rowKeys;

  /// Range name to where its numbers come from, in file order.
  final Map<String, RangeSource> ranges;

  /// The lines of the README's support table, in order.
  final List<Claim> claims;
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

/// How a row relates to the base of its check.
enum RowClass {
  /// At most one value away from the base choice.
  base,

  /// The same choices as an earlier row, on another runner.
  portability,

  /// More than one value away from the base choice.
  pairwise,

  /// Runs on a runner whose version is newer than the newest supported one.
  ahead,

  /// Sits on a cell that an argued rule with `rests_on` judges: it tests the
  /// assumption the argument makes, so it runs rarely.
  sample,
}

/// How many runs a class takes part in, from the class that takes part in
/// every run to the one that takes part in the fewest: base and portability
/// belong to a plain run, pairwise, ahead and sample only to a run that names
/// them. Two classes of the same number run in the same sets of runs.
int rowClassRarity(RowClass rowClass) => switch (rowClass) {
      RowClass.base => 0,
      RowClass.portability => 1,
      RowClass.pairwise => 2,
      RowClass.ahead => 2,
      RowClass.sample => 2,
    };

/// The class as written in the matrix and in a table's class column: `base`,
/// `portability`, `pairwise`, `ahead` or `sample`.
String rowClassName(RowClass rowClass) => switch (rowClass) {
      RowClass.base => 'base',
      RowClass.portability => 'portability',
      RowClass.pairwise => 'pairwise',
      RowClass.ahead => 'ahead',
      RowClass.sample => 'sample',
    };

/// One CI row, derived from a [RowSpec]. A row normally sits on one cell; a
/// walk row runs one value of a table's walk column at a time and sits on
/// every cell of its walk, so it holds a list of cell ids.
class RunRow {
  /// Creates a row.
  const RunRow(
    this.name,
    this.rowClass,
    this.runner,
    this.check,
    this.args,
    this.keys,
    this.timeoutMinutes,
    this.cells,
    this.walked, {
    this.hung,
    this.grant = const <String, String>{},
    this.grantWhy,
    this.onForks = false,
    this.stage,
    this.stageAfter,
    this.label,
    this.virtualMac,
    this.noVirtualMacWhy,
    this.needsKey = false,
    this.alsoIn = const <String>[],
    this.onlyIn = const <String>[],
    this.hardware = const Hardware(),
    this.draws = 0,
  });

  /// How many draws the row's runner may take; 0 for a row that is not drawn.
  final int draws;

  /// What the row asks of its processor, joined from its check, its values and
  /// itself; empty when none ask.
  final Hardware hardware;

  /// The check's `also_in`.
  final List<String> alsoIn;

  /// The check's `only_in`.
  final List<String> onlyIn;

  /// The runner key when it is a label the places file claims, which the row
  /// claims and its first step compares with the machine it runs on.
  final String? label;

  /// The machine that may stand in for the row's label; null when none may.
  final VirtualMac? virtualMac;

  /// Why a row of a [label] has no virtual Mac; null when it has one.
  final String? noVirtualMacWhy;

  /// Whether the row's own keys boot a machine that needs the image key,
  /// whatever the run's switch says.
  final bool needsKey;

  /// The check's `on_forks`.
  final bool onForks;

  /// The GITHUB_TOKEN scopes the row's job holds: its check's `permissions`;
  /// empty means the default.
  final Map<String, String> grant;

  /// The check's `permissions_why`; null when the row holds no grant.
  final String? grantWhy;

  /// The value of the staged factor this row runs; null for a row that is not
  /// a stage.
  final String? stage;

  /// The value of the staged factor before [stage]; null for the first stage
  /// and for a row that is not a stage.
  final String? stageAfter;

  /// The row's name.
  final String name;

  /// The row's class.
  final RowClass rowClass;

  /// The runner key.
  final String runner;

  /// The make target.
  final String check;

  /// The `NAME=value` pairs, in factor order. A walk row hands its factor's
  /// values to the check as one comma-joined word.
  final List<String> args;

  /// The row keys the row needs, as text.
  final Map<String, String> keys;

  /// The job's timeout_minutes in minutes: the row's own, else the check's, else for
  /// a walk row the check's minutes outside the walk plus its values' limits;
  /// plus one expiry of the check's inner bound times the row's slowdown.
  final int timeoutMinutes;

  /// The ids of the cells the row sits on, in table order.
  final List<String> cells;

  /// Whether the row is a walk row (one value of a table's `walks` column).
  /// A walk row runs in its class's `matrix-<class>-one-at-a-time` block,
  /// whatever its runner; every other row runs in `matrix-<class>`.
  final bool walked;

  /// The make target that names what never finished, run after the row's
  /// target was ended at its limit; null when the check states none.
  final String? hung;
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

/// The verdict of one cell; a null [verdict] means no verdict.
class CellVerdict {
  /// Creates a verdict. [sampled] is set on a run cell whose argued rule with
  /// `rests_on` a row tests.
  const CellVerdict(this.cell, this.verdict, this.rule, this.rows, this.restsOn,
      {this.unseen = const <String>[], this.sampled = false});

  /// The cell judged.
  final Cell cell;

  /// The verdict, or null when nothing judges the cell.
  final Verdict? verdict;

  /// The index of the matching rule, when a rule judged it.
  final int? rule;

  /// The names of the rows on the cell.
  final List<String> rows;

  /// The id of the cell a rule's `rests_on` points at.
  final String? restsOn;

  /// The value pairs the verdict assumes do not interact, each as
  /// `<f>=<value> with <g>=<value>`; empty when no `rests_on` is named.
  final List<String> unseen;

  /// Whether a row on this run cell samples an argued rule with `rests_on`.
  final bool sampled;
}

/// One shipped file of a world's artifact table and the run rows that load it.
class ArtifactReport {
  /// Creates an artifact report.
  const ArtifactReport(this.file, this.rows, this.cells, this.roadmap);

  /// The file, as the table names it.
  final String file;

  /// The names of the rows that run a cell this file ships; empty for a gap.
  final List<String> rows;

  /// How many cells ship the file.
  final int cells;

  /// The roadmap line of the `todo` rule that judges the file's cells; set for
  /// a gap only, when such a rule exists.
  final String? roadmap;
}

/// One `independent` claim and the cells it turns covered: the cells covered
/// with the claim and not without it.
class IndependentReport {
  /// Creates an independence report.
  const IndependentReport(this.factors, this.why, this.cells);

  /// The two factor names the claim says do not interact.
  final Set<String> factors;

  /// The reason the claim gives.
  final String why;

  /// The ids of the cells the claim turns covered.
  final List<String> cells;
}

/// Everything the gate found about one world.
class WorldReport {
  /// Creates a report.
  const WorldReport(
    this.world,
    this.combinations,
    this.verdicts,
    this.problems, {
    this.artifacts = const <ArtifactReport>[],
    this.independents = const <IndependentReport>[],
  });

  /// One entry per file of the world's artifact table, in table order.
  final List<ArtifactReport> artifacts;

  /// One entry per `independent` claim, in model order.
  final List<IndependentReport> independents;

  /// The world reported.
  final World world;

  /// The size of the full product.
  final int combinations;

  /// One verdict per existing cell, in order.
  final List<CellVerdict> verdicts;

  /// Every problem found.
  final List<Problem> problems;
}
