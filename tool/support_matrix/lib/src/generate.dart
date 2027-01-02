/// Writes the text blocks the workflows and the Makefile carry.
library;

import 'package:yaml/yaml.dart';

import 'calls.dart';
import 'jobs.dart';
import 'lock.dart';
import 'releases.dart';
import 'rows.dart';
import 'space.dart';
import 'types.dart';

/// The generated blocks by name, and what stopped a part of them.
class Generated {
  /// Creates a result.
  const Generated(this.blocks, this.problems,
      {this.rowJobs = const <RowJob>[],
      this.planTable = '',
      this.notices = const <String>[],
      this.elsewhere = const <String, List<RunRow>>{},
      this.strangersJobs = const <RowJob>[],
      this.strangersRunnerLabels = ''});

  /// The jobs of the block `strangers-rows`, the strangers' road.
  final List<RowJob> strangersJobs;

  /// The `runner-labels` block of the file that holds the block `strangers-rows`.
  final String strangersRunnerLabels;

  /// Check name to its rows, for the checks whose rows are written into other
  /// workflows (`also_in`, `only_in`), in the blocks `rows-of-<check>`.
  final Map<String, List<RunRow>> elsewhere;

  /// What a reader should know and nothing is wrong with, one line each.
  final List<String> notices;

  /// Block name to its text; every text ends in a newline.
  final Map<String, String> blocks;

  /// What is wrong with the model for the blocks.
  final List<Problem> problems;

  /// The rows jobs the `rows` block holds, in id order.
  final List<RowJob> rowJobs;

  /// The text of `tool/support.plan.json`, the table the plan action reads.
  final String planTable;
}

/// Generates the block `rows`, the whole rows jobs (see `jobs.dart`), for the
/// steps text [rowSteps]; `fast`, `make-check` and, for a model with claims,
/// `readme`; and `unread`, the `unread:` key of the classes action's `with:`,
/// for a model with an `unread` list.
///
/// Every row and every fast line carries its `timeout_minutes:` in minutes, the limit
/// of its make target; a row of the `rows` block also carries `job_timeout_minutes:`,
/// the limit its job runs under ([reportMinutes] more).
/// A check whose base cell does not exist is a `no-base-cell` problem and
/// has no line in `fast`; one whose capability template needs a number its
/// range lacks is a `no-number` problem and has none either. [lock] holds the
/// numbers of the model's ranges, and [systemReleases] the names and years the `readme`
/// block says them by. [pubspec] is the text of `pubspec.yaml`,
/// which a model with `doc_link` needs; see [docLinkLine].
Generated generateBlocks(
  Model model,
  List<RunRow> rows, [
  Lock? lock,
  String? pubspec,
  String rowSteps = '',
  SystemReleases systemReleases = const SystemReleases(<String, List<SystemRelease>>{}, <ArchEnd>[]),
  String strangersSteps = '',
]) {
  final List<Problem> problems = <Problem>[];
  final List<Check> notInCheck = <Check>[
    for (final Check check in model.checks.values)
      if (!check.isLocal && check.notInCheck == null) check,
  ];

  final List<RowJob> jobs = rowJobsOf(<RunRow>[
    for (final RunRow row in rows)
      if (row.onlyIn.isEmpty) row,
  ], virtualMacs: model.virtualMacs);
  // A chain would ask the strangers' reviewer to approve every draw.
  final List<RowJob> strangers = model.virtualMacs
      ? strangersJobsOf(rowJobsOf(<RunRow>[
          for (final RunRow row in rows)
            if (row.onlyIn.isEmpty) row,
        ], virtualMacs: model.virtualMacs, chained: false))
      : const <RowJob>[];
  final List<String> strangersLabels = runnerKeysOf(strangers).toList()..sort();
  final Map<String, List<RunRow>> elsewhere = <String, List<RunRow>>{};
  for (final RunRow row in rows) {
    if (row.alsoIn.isNotEmpty || row.onlyIn.isNotEmpty) {
      elsewhere.putIfAbsent(row.check, () => <RunRow>[]).add(row);
    }
  }
  final List<String> fast = <String>[];
  for (final Check check in notInCheck) {
    final Map<String, String>? keys =
        _baseKeys(model, check, problems, lock);
    if (keys == null) {
      continue;
    }
    // A quick line runs on the first runner, so a check with an inner bound
    // takes that runner's slowdown and one full expiry of the bound, as a row does.
    final int? inner = check.innerLimitSeconds;
    final Runner? first =
        model.runners.values.isEmpty ? null : model.runners.values.first;
    final int slowdown = first?.slowdown ?? 1;
    if (inner != null && first != null && first.slowdown == null) {
      problems.add(Problem('no-slowdown',
          '${check.name}: the check states inner_limit_seconds and the first runner, where its quick line runs, states no slowdown'));
    }
    final int timeoutMinutes =
        inner == null ? check.timeoutMinutes : check.timeoutMinutes + (inner * slowdown + 59) ~/ 60;
    fast.add('- { ${<String>[
      'name: "${check.title}"',
      'make: ${check.name}',
      if (inner != null) 'args: "SLOWDOWN=$slowdown"',
      if (check.group == 'static') 'unread: keep',
      for (final MapEntry<String, String> c in keys.entries)
        '${c.key}: ${scalarOf(c.value)}',
      'timeout_minutes: $timeoutMinutes',
    ].join(', ')} }');
  }

  final List<String> readme = <String>[];
  if (model.claims.isNotEmpty && lock != null) {
    readme.addAll(<String>[
      '| Target | Architectures | Oldest | Newest |',
      '|---|---|---|---|',
      for (final SupportedLine line in supportedLines(model, lock, systemReleases, problems))
        '| ${<String>[line.claim.target, line.arch, line.oldest, line.newest].map(_cell).join(' | ')} |',
    ]);
    if (model.docLink != null) {
      readme.addAll(<String>['', docLinkLine(model, pubspec)]);
    }
  }

  final List<String> labels = runnerKeysOf(jobs).toList()..sort();
  return Generated(<String, String>{
    'rows': rowJobsText(jobs, rowSteps),
    'strangers-rows':
        rowJobsText(strangers, strangersSteps, environment: strangersEnvironment),
    'runner-labels': "runner-labels: '${labels.join(' ')}'\n",
    'fast': _lines(fast),
    'make-check': 'check: ${notInCheck.map((Check c) => c.name).join(' ')}\n',
    if (readme.isNotEmpty) 'readme': _lines(readme),
    if (model.unread != null)
      'unread': _lines(<String>[
        'unread: |',
        for (final String pattern in model.unread!) '  $pattern',
      ]),
  },
      problems,
      rowJobs: jobs,
      planTable: planTableJson(jobs, virtualMacs: model.virtualMacs, strangers: strangers),
      notices: hostedNotices(rows),
      elsewhere: elsewhere,
      strangersJobs: strangers,
      strangersRunnerLabels: "runner-labels: '${strangersLabels.join(' ')}'\n");
}

/// The last line of the `readme` block for a model with `doc_link`: a link to
/// the model's document at the tag `v<version>` of the pubspec's `version:`,
/// the tag `release.sh` makes from the changelog's version.
///
/// [pubspec] is the text of `pubspec.yaml`, or null when there is none. The
/// repository is the model's own, else the pubspec's `repository:`. Throws a
/// [FormatException] at `doc_link` when the repository or the version is
/// missing, and at `doc_link.repository` (or `doc_link` for the pubspec's)
/// when the repository, after its trailing `/` and `.git` are removed, is not
/// `https://github.com/<owner>/<repo>`.
String docLinkLine(Model model, String? pubspec) {
  Object? root;
  if (pubspec != null) {
    try {
      root = loadYaml(pubspec);
    } on YamlException catch (error) {
      throw FormatException('doc_link: pubspec.yaml: ${error.message}');
    }
  }
  final Object? version = root is YamlMap ? root['version'] : null;
  if (version is! String || version.trim().isEmpty) {
    throw const FormatException('doc_link: pubspec.yaml has no version:');
  }
  final String? given = model.docLink?.repository;
  Object? repository = given;
  if (repository == null && root is YamlMap) {
    repository = root['repository'];
  }
  if (repository is! String || repository.trim().isEmpty) {
    throw const FormatException(
        'doc_link: no repository: set doc_link.repository or the pubspec\'s repository:');
  }
  String address = repository.trim();
  if (address.endsWith('/')) {
    address = address.substring(0, address.length - 1);
  }
  if (address.endsWith('.git')) {
    address = address.substring(0, address.length - 4);
  }
  if (!_githubAddress.hasMatch(address)) {
    final String at =
        given != null ? 'doc_link.repository' : 'doc_link: pubspec.yaml repository';
    throw FormatException(
        '$at: "$repository" is not of the form https://github.com/<owner>/<repo>');
  }
  final String path = model.doc!;
  return 'Every cell, its verdict and its command: '
      '[$path]($address/blob/v$version/$path)';
}

/// A GitHub repository address: https, the host, and two path parts.
final RegExp _githubAddress =
    RegExp(r'^https://github\.com/[^/?#\s]+/[^/?#\s]+$');

String _cell(String text) => text.replaceAll('|', r'\|');

String _lines(List<String> lines) =>
    lines.isEmpty ? '' : '${lines.join('\n')}\n';

/// The keys of [check]'s base cell, or null after a problem.
Map<String, String>? _baseKeys(
  Model model,
  Check check,
  List<Problem> problems,
  Lock? lock,
) {
  final Map<String, String> keys =
      Map<String, String>.of(check.keys);
  final String? worldName = check.world;
  if (worldName == null) {
    return keys;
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
        // A found factor's base is its first value, which the draw takes as it comes.
        final String? value = factor.found ? factor.values.first.name : first?.at[factor.name];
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
  String valueOf(String name) =>
      values[world.factors.indexWhere((Factor f) => f.name == name)];
  for (int i = 0; i < world.factors.length; i++) {
    final Factor factor = world.factors[i];
    if (factor.from == FactorSource.check) {
      continue;
    }
    final String? rangeName = rangeNameFor(factor, valueOf);
    for (final MapEntry<String, String> entry
        in factor.valueNamed(values[i]).keysFor(valueOf).entries) {
      final String? filled = fillForRange(model, lock, rangeName, entry.value);
      if (filled == null) {
        problems.add(
            noNumber(model, lock, rangeName, entry.value, check.name)!);
        return null;
      }
      keys[entry.key] = refineKey(keys[entry.key], filled) ?? filled;
    }
  }
  return keys;
}
