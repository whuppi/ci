/// Says the versions of a claim in words a reader knows: the name, the number and
/// the year of a system's release, and the year of a browser's.
library;

import 'dart:io';

import 'package:yaml/yaml.dart';

import 'calls.dart';
import 'lock.dart';
import 'types.dart';

/// Where a row of the table was read: a page and its words.
class ReleaseSource {
  /// Creates a source.
  const ReleaseSource(this.page, this.quote, this.read);

  /// The address of the page.
  final String page;

  /// The words of the page that state the row.
  final String quote;

  /// The day the page was read, for a page that has no commit to name.
  final String? read;
}

/// One release of a system.
class SystemRelease {
  /// Creates a release.
  const SystemRelease(this.version, this.says, this.year, this.sources, this.carriedBy);

  /// The number a range names it by, such as `24` or `2.28`.
  final String version;

  /// The words of a cell, such as `7.0, API 24` or `Monterey 12`.
  final String says;

  /// The year it was released.
  final int year;

  /// The pages it was read from.
  final List<ReleaseSource> sources;

  /// The first release of each distribution that has it, for a C library.
  final List<String> carriedBy;

  /// The text of its cell.
  String get cell =>
      '$says ($year)${carriedBy.isEmpty ? '' : ': ${carriedBy.join(', ')}'}';
}

/// An architecture a system stops running on.
class ArchEnd {
  /// Creates an end.
  const ArchEnd(this.system, this.arch, this.newest, this.quote);

  /// The system's id.
  final String system;

  /// The architecture, as Flutter's file writes it.
  final String arch;

  /// The newest version that runs on it.
  final String newest;

  /// The sentence of Flutter's file that says so.
  final String quote;
}

/// The table `data/system_releases.yaml` of the tool.
class SystemReleases {
  /// Creates a table.
  const SystemReleases(this.systems, this.archEnds);

  /// System id to its releases, in the table's order.
  final Map<String, List<SystemRelease>> systems;

  /// The architectures that end.
  final List<ArchEnd> archEnds;

  /// The release of [system] that is [version], whatever trailing `.0` either has.
  SystemRelease? find(String system, String version) {
    for (final SystemRelease release in systems[system] ?? const <SystemRelease>[]) {
      if (compareVersions(release.version, version) == 0) {
        return release;
      }
    }
    return null;
  }
}

/// The table's path, as a problem names it.
const String releasesPath = 'tool/support_matrix/data/system_releases.yaml of whuppi/ci';

/// Reads the table of the tool in the folder [toolDirectory].
SystemReleases systemReleasesOfTool(String toolDirectory) =>
    readSystemReleases(File('$toolDirectory/data/system_releases.yaml').readAsStringSync());

/// Reads the table from [yamlText]. Throws a [FormatException] for a row without
/// its words, its year, a page or a quote.
SystemReleases readSystemReleases(String yamlText) {
  final Object? root = loadYaml(yamlText);
  if (root is! YamlMap || root['systems'] is! YamlMap || root['arch_ends'] is! YamlList) {
    throw const FormatException('system_releases: must have systems and arch_ends');
  }
  final Map<String, List<SystemRelease>> systems = <String, List<SystemRelease>>{};
  for (final MapEntry<dynamic, dynamic> system in (root['systems'] as YamlMap).entries) {
    systems['${system.key}'] = <SystemRelease>[
      for (final MapEntry<dynamic, dynamic> row in (system.value as YamlMap).entries)
        _release('${system.key}.${row.key}', '${row.key}', row.value),
    ];
  }
  return SystemReleases(systems, <ArchEnd>[
    for (final Object? row in root['arch_ends'] as YamlList)
      ArchEnd(_text(row, 'system', 'arch_ends'), _text(row, 'arch', 'arch_ends'),
          _text(row, 'newest', 'arch_ends'), _text(row, 'quote', 'arch_ends')),
  ]);
}

SystemRelease _release(String at, String version, Object? row) {
  final Object? year = row is YamlMap ? row['year'] : null;
  final Object? sources = row is YamlMap ? row['sources'] : null;
  if (year is! int || sources is! YamlList || sources.isEmpty) {
    throw FormatException('system_releases.$at: needs a year and at least one source');
  }
  final Object? carried = (row as YamlMap)['carried_by'];
  final List<ReleaseSource> all = <ReleaseSource>[
    for (final Object? source in <Object?>[...sources, if (carried is YamlList) ...carried])
      ReleaseSource(_text(source, 'page', at), _text(source, 'quote', at),
          source is YamlMap && source['read'] != null ? '${source['read']}' : null),
  ];
  return SystemRelease(version, _text(row, 'says', at), year, all, <String>[
    if (carried is YamlList)
      for (final Object? distribution in carried) _text(distribution, 'name', at),
  ]);
}

String _text(Object? row, String key, String at) {
  final Object? value = row is YamlMap ? row[key] : null;
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('system_releases.$at.$key: must be non-empty text');
  }
  return value;
}

/// The system whose releases [range] speaks of: its `releases`, else the one it
/// tracks, else null.
String? releaseSystemOf(RangeSource range) {
  final (String, String)? track = trackOf(range);
  return range.releases ?? (track != null && track.$1 == nativeKind ? track.$2 : null);
}

/// One line of the support table.
class SupportedLine {
  /// Creates a line.
  const SupportedLine(this.claim, this.arch, this.oldest, this.newest, this.releases);

  /// The claim it says.
  final Claim claim;

  /// The architectures of the line.
  final String arch;

  /// The oldest supported version, in words.
  final String oldest;

  /// The newest supported version, in words.
  final String newest;

  /// The releases its two cells name.
  final List<SystemRelease> releases;
}

final RegExp _andNewer = RegExp(r'^(.+) and newer$');
final RegExp _toRange = RegExp(r'^(.+?) to (.+)$');

/// The first and the last part of a phrase in its own words; the last is null for
/// `<floor> and newer`.
(String, String?) phraseEnds(String phrase) {
  final RegExpMatch? open = _andNewer.firstMatch(phrase);
  if (open != null) {
    return (open.group(1)!, null);
  }
  final RegExpMatch? range = _toRange.firstMatch(phrase);
  if (range != null) {
    return (range.group(1)!, range.group(2));
  }
  final List<String> parts = phrase.split(',');
  return (parts.first.trim(), parts.last.trim());
}

/// The word for a newest version that no maker's number bounds: the rows run the
/// newest there is, and a number would be old the day it is printed.
const String newestWord = 'newest';

/// The lines of the support table: one for each claim of [model], and two for a
/// claim whose system stops running on one of its architectures. What stops a cell
/// is added to [problems]: a release [table] lacks is `unknown-release`, and a
/// browser's floor the lock holds no date for is `stale-lock`.
List<SupportedLine> supportedLines(
    Model model, Lock lock, SystemReleases table, List<Problem> problems) {
  final List<SupportedLine> lines = <SupportedLine>[];
  for (final Claim claim in model.claims) {
    final RangeFacts? facts = lock.ranges[claim.range];
    final RangeSource? range = model.ranges[claim.range];
    if (facts == null || range == null) {
      problems.add(Problem(
          'stale-lock', 'claim ${claim.target}: the lock has no range "${claim.range}"'));
      continue;
    }
    final String? floor = effectiveFloor(model, lock, claim.range);
    final String? system = releaseSystemOf(range);
    if (system != null) {
      lines.addAll(_systemLines(claim, facts, system, floor, table, problems));
      continue;
    }
    if (range.computed || trackOf(range)?.$1 == bcdKind) {
      lines.add(SupportedLine(claim, facts.arch,
          floor == null ? '' : _browserCell(claim, lock, facts, floor, problems),
          facts.newest ?? newestWord, const <SystemRelease>[]));
      continue;
    }
    final (String, String?) ends = phraseEnds(facts.phrase);
    lines.add(SupportedLine(
        claim, facts.arch, ends.$1, ends.$2 ?? newestWord, const <SystemRelease>[]));
  }
  return lines;
}

String _browserCell(
    Claim claim, Lock lock, RangeFacts facts, String floor, List<Problem> problems) {
  final String? date = facts.released?[floor];
  if (date == null && lock.sources?['bcd'] != null) {
    problems.add(Problem('stale-lock',
        'claim ${claim.target}: the lock has no release date of version $floor; run lock'));
  }
  // The date is optional in the data's own schema: without one the number stands alone.
  return date == null || date.isEmpty ? floor : '$floor (${date.substring(0, 4)})';
}

List<SupportedLine> _systemLines(Claim claim, RangeFacts facts, String system, String? floor,
    SystemReleases table, List<Problem> problems) {
  final List<SystemRelease> named = <SystemRelease>[];
  String cell(String version) {
    final SystemRelease? release = table.find(system, version);
    if (release == null) {
      problems.add(Problem('unknown-release',
          'claim ${claim.target}: $releasesPath has no row for $system $version'));
      return version;
    }
    if (!named.contains(release)) {
      named.add(release);
    }
    return release.cell;
  }

  final String oldest = floor == null ? '' : cell(floor);
  final String? newest = facts.newest;
  if (newest == null) {
    return <SupportedLine>[SupportedLine(claim, facts.arch, oldest, newestWord, named)];
  }
  final List<String> archs = <String>[for (final String a in facts.arch.split(',')) a.trim()];
  final List<ArchEnd> ends = <ArchEnd>[
    for (final ArchEnd end in table.archEnds)
      if (end.system == system &&
          compareVersions(end.newest, newest) < 0 &&
          archs.any((String a) => cardWords(a).contains(end.arch.toLowerCase())))
        end,
  ];
  bool ended(String arch) =>
      ends.any((ArchEnd e) => cardWords(arch).contains(e.arch.toLowerCase()));
  final List<String> going = <String>[for (final String a in archs) if (!ended(a)) a];
  return <SupportedLine>[
    if (going.isNotEmpty) SupportedLine(claim, going.join(', '), oldest, cell(newest), named),
    for (final ArchEnd end in ends)
      SupportedLine(
          claim,
          archs.where((String a) => cardWords(a).contains(end.arch.toLowerCase())).join(', '),
          oldest,
          cell(end.newest),
          named),
  ];
}

/// A `stale-arch-end` problem for each end whose sentence [flutterFile], the text of
/// Flutter's supported-platforms file, no longer holds, of the systems the ranges of
/// [model] speak of.
List<Problem> archEndProblems(Model model, SystemReleases table, String flutterFile) {
  final Set<String?> systems = model.ranges.values.map(releaseSystemOf).toSet();
  final String text = flutterFile.replaceAll(RegExp(r'\s+'), ' ');
  return <Problem>[
    for (final ArchEnd end in table.archEnds)
      if (systems.contains(end.system) && !text.contains(end.quote))
        Problem('stale-arch-end',
            "Flutter's file no longer says \"${end.quote}\"; read it again and correct arch_ends in $releasesPath"),
  ];
}
