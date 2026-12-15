/// Writes the text blocks the workflows and the Makefile carry.
library;

import 'package:yaml/yaml.dart';

import 'calls.dart';
import 'lock.dart';
import 'rows.dart';
import 'space.dart';
import 'types.dart';

/// The generated blocks by name, and what stopped a part of them.
class Generated {
  /// Creates a result.
  const Generated(this.blocks, this.problems);

  /// Block name to its text; every text ends in a newline.
  final Map<String, String> blocks;

  /// What is wrong with the model for the blocks.
  final List<Problem> problems;
}

/// Generates the blocks `matrix-<class>` for every row class, `matrix-<class>`
/// `-one-at-a-time` for the walk rows, `fast`, `make-check` and, for a model
/// with claims, `readme`; and `unread`, the `unread:` key of the classes
/// action's `with:`, for a model with an `unread` list.
///
/// Each `matrix-<class>` block holds the rows of that class that are not walk
/// rows, whatever their runner. Each `matrix-<class>-one-at-a-time` block holds
/// the walk rows of that class: those jobs hold `strategy.max-parallel: 1`, so
/// one machine works at a time through a walk. A block with no rows is
/// empty, and `check` refuses a model whose workflow carries a block for an
/// empty class or lacks one for a class with rows (`bad-matrix-block`), since
/// GitHub fails a matrix with no values.
///
/// Every row and every fast line carries its `timeout_minutes:` in minutes, the limit
/// its job runs under.
/// A check whose base cell does not exist is a `no-base-cell` problem and
/// has no line in `fast`; one whose capability template needs a number its
/// range lacks is a `no-number` problem and has none either. [lock] holds the
/// numbers of the model's ranges. [pubspec] is the text of `pubspec.yaml`,
/// which a model with `doc_link` extraCalls; see [docLinkLine].
Generated generateBlocks(
  Model model,
  List<RunRow> rows, [
  Lock? lock,
  String? pubspec,
]) {
  final List<Problem> problems = <Problem>[];
  final List<Check> notInCheck = <Check>[
    for (final Check check in model.checks.values)
      if (!check.isLocal && check.notInCheck == null) check,
  ];

  // A walk is never base, so base has no one-at-a-time block.
  final Map<String, List<String>> matrix = <String, List<String>>{
    for (final RowClass rowClass in RowClass.values) ...<String, List<String>>{
      rowClassName(rowClass): <String>[],
      if (rowClass != RowClass.base)
        '${rowClassName(rowClass)}-one-at-a-time': <String>[],
    },
  };
  for (final RunRow row in rows) {
    final String name = row.walked
        ? '${rowClassName(row.rowClass)}-one-at-a-time'
        : rowClassName(row.rowClass);
    matrix[name]!.add('- { ${<String>[
      'name: "${row.name}"',
      'runner: ${row.runner}',
      'make: ${row.check}',
      if (row.args.isNotEmpty) 'args: "${row.args.join(' ')}"',
      for (final MapEntry<String, String> c in row.capabilities.entries)
        '${c.key}: ${_scalar(c.value)}',
      'timeout_minutes: ${row.timeoutMinutes}',
      if (row.hung != null) 'hung: ${row.hung}',
      'class: ${rowClassName(row.rowClass)}',
    ].join(', ')} }');
  }

  final List<String> fast = <String>[];
  for (final Check check in notInCheck) {
    final Map<String, String>? capabilities =
        _baseCapabilities(model, check, problems, lock);
    if (capabilities == null) {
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
      for (final MapEntry<String, String> c in capabilities.entries)
        '${c.key}: ${_scalar(c.value)}',
      'timeout_minutes: $timeoutMinutes',
    ].join(', ')} }');
  }

  final List<String> readme = <String>[];
  if (model.claims.isNotEmpty && lock != null) {
    readme.addAll(<String>[
      '| Target | Architectures | Supported versions |',
      '|---|---|---|',
    ]);
    for (final Claim claim in model.claims) {
      final RangeFacts? facts = lock.ranges[claim.range];
      if (facts == null) {
        problems.add(Problem('stale-lock',
            'claim ${claim.target}: the lock has no range "${claim.range}"'));
        continue;
      }
      final String phrase = supportedPhrase(model, lock, claim.range, facts);
      readme.add('| ${_cell(claim.target)} | ${_cell(facts.arch)} | '
          '${_cell(phrase)} |');
    }
    if (model.docLink != null) {
      readme.addAll(<String>['', docLinkLine(model, pubspec)]);
    }
  }

  return Generated(<String, String>{
    for (final String block in matrix.keys) 'matrix-$block': _lines(matrix[block]!),
    'fast': _lines(fast),
    'make-check': 'check: ${notInCheck.map((Check c) => c.name).join(' ')}\n',
    if (readme.isNotEmpty) 'readme': _lines(readme),
    if (model.unread != null)
      'unread': _lines(<String>[
        'unread: |',
        for (final String pattern in model.unread!) '  $pattern',
      ]),
  }, problems);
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

/// [value] as a YAML scalar of a generated line: `true` and `false` as they
/// are, every other text in quotes, so a version such as `37.0` or `16.0`
/// stays the text it is and never becomes a number that loses its `.0`.
String _scalar(String value) =>
    value == 'true' || value == 'false' ? value : '"$value"';

/// The capabilities of [check]'s base cell, or null after a problem.
Map<String, String>? _baseCapabilities(
  Model model,
  Check check,
  List<Problem> problems,
  Lock? lock,
) {
  final Map<String, String> capabilities =
      Map<String, String>.of(check.capabilities);
  final String? worldName = check.world;
  if (worldName == null) {
    return capabilities;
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
        final String? value = first?.at[factor.name];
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
        in factor.valueNamed(values[i]).capabilitiesFor(valueOf).entries) {
      final String? filled = fillForRange(model, lock, rangeName, entry.value);
      if (filled == null) {
        problems.add(
            noNumber(model, lock, rangeName, entry.value, check.name)!);
        return null;
      }
      capabilities[entry.key] = refineCapability(capabilities[entry.key], filled) ?? filled;
    }
  }
  return capabilities;
}
