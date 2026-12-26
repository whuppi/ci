/// Judges every existing cell of a world.
library;

import 'artifacts.dart';
import 'coverage.dart';
import 'lock.dart';
import 'rows.dart';
import 'space.dart';
import 'types.dart';

/// The problems of two ranges that an argued verdict's `rests_on` puts side by
/// side, for a cell whose range the `rests_on` changes.
typedef RangeCheck = List<Problem> Function(String range, String other);


/// Gives each existing cell of [world] a verdict and collects what is wrong.
///
/// A cell is `tested` when a row sits on it, `covered` when tested cells show all
/// its counted value pairs, else it takes the first rule whose region holds.
/// [rows] are the derived rows; those on the world's cells are its run cells.
/// [roadmapText] is the text a `todo` rule's `roadmap` must occur in.
WorldReport judge(
  World world,
  List<RunRow> rows,
  String? roadmapText, {
  RangeCheck? compareRanges,
  List<Map<String, String>>? artifacts,
  List<String>? Function(String card)? listedWords,
}) {
  final List<Cell> cells = existing(world);
  final Placement placement = placeRuns(world, rows);
  final Coverage coverage =
      Coverage(world, cells, placement.rowsByCellId.keys.toSet());
  final ArtifactSource? source = world.artifacts;
  String? fileOf(Cell cell) =>
      source == null || artifacts == null ? null : shippedFileOf(source, artifacts, cell.value);
  final Set<String> runFiles = <String>{
    for (final Cell cell in cells)
      if (placement.rowsByCellId.containsKey(cell.id) && fileOf(cell) != null) fileOf(cell)!,
  };

  final List<Problem> problems = <Problem>[
    ...placement.problems,
    ...coverage.groupProblems(),
  ];

  final List<CellVerdict> verdicts = <CellVerdict>[];
  final Set<int> used = <int>{};
  final Set<String> compared = <String>{};
  for (final Cell cell in cells) {
    final List<String>? onCell = placement.rowsByCellId[cell.id];
    if (onCell != null) {
      // A row on a cell that an argued rule with `rests_on` judges samples that
      // rule: the rule is used, so it is not stale.
      final int? first = _firstHolding(world, cell);
      final bool sampled = first != null &&
          world.rules[first].verdict == Verdict.argued &&
          world.rules[first].restsOn.isNotEmpty;
      if (first != null && sampled) {
        used.add(first);
      }
      verdicts.add(CellVerdict(cell, Verdict.tested, null, onCell, null,
          sampled: sampled));
      continue;
    }
    final String? file = fileOf(cell);
    if (coverage.covered(cell) && (file == null || runFiles.contains(file))) {
      verdicts.add(CellVerdict(cell, Verdict.covered, null, const <String>[], null));
      continue;
    }
    int? index;
    for (int i = 0; i < world.rules.length; i++) {
      if (world.rules[i].at.holds(cell)) {
        index = i;
        break;
      }
    }
    if (index == null) {
      verdicts.add(CellVerdict(cell, null, null, const <String>[], null));
      problems.add(Problem('no-verdict', '${cell.id} has no verdict'));
      continue;
    }
    used.add(index);
    final Rule rule = world.rules[index];
    if (rule.verdict == Verdict.upstream || rule.verdict == Verdict.argued) {
      problems.addAll(_unlistedValues(world, cell, listedWords));
    }
    if (rule.restsOn.isEmpty) {
      verdicts.add(CellVerdict(cell, rule.verdict, index, const <String>[], null));
      continue;
    }
    final Set<int> swapped = <int>{
      for (int i = 0; i < cell.values.length; i++)
        if (rule.restsOn.containsKey(world.factors[i].name) &&
            rule.restsOn[world.factors[i].name] != cell.values[i])
          i,
    };
    final List<(int, int)> unseen =
        rule.verdict == Verdict.argued ? coverage.unseen(cell) : const <(int, int)>[];
    for (final (int, int) pair in unseen) {
      if (!swapped.contains(pair.$1) && !swapped.contains(pair.$2)) {
        problems.add(Problem('rests-on-leaves-pairs',
            '${cell.id} rests on ${_swap(cell, rule.restsOn).id} and leaves '
            '${_pairText(cell, pair)} unseen; the rests_on swaps neither factor'));
      }
    }
    if (rule.verdict == Verdict.argued) {
      final Cell argued = _swap(cell, rule.restsOn);
      final String? there = fileOf(argued);
      if (file != null && there != null && file != there) {
        problems.add(Problem('rests-on-other-artifact',
            '${cell.id} rests on ${argued.id}, which ships $there, not $file'));
      }
    }
    if (rule.verdict == Verdict.argued && compareRanges != null) {
      final Cell target = _swap(cell, rule.restsOn);
      for (final Factor factor in world.factors) {
        final String? here = rangeNameFor(factor, cell.value);
        final String? there = rangeNameFor(factor, target.value);
        if (here != null && there != null && here != there && compared.add('$here|$there')) {
          problems.addAll(compareRanges(here, there));
        }
      }
    }
    verdicts.add(CellVerdict(cell, rule.verdict, index, const <String>[],
        _swap(cell, rule.restsOn).id,
        unseen: <String>[for (final (int, int) pair in unseen) _pairText(cell, pair)]));
  }

  for (int i = 0; i < world.rules.length; i++) {
    if (!used.contains(i)) {
      problems.add(Problem('stale-rule',
          'verdicts[$i] (${_describe(world.rules[i].at)}) judges no cell'));
    }
  }

  final Map<String, CellVerdict> byId = <String, CellVerdict>{
    for (final CellVerdict verdict in verdicts) verdict.cell.id: verdict,
  };
  for (final CellVerdict verdict in verdicts) {
    final String? restsOn = verdict.restsOn;
    if (restsOn == null) {
      continue;
    }
    final CellVerdict? target = byId[restsOn];
    if (target == null) {
      problems.add(Problem('rests-on-missing',
          '${verdict.cell.id} rests on $restsOn, which does not exist'));
    } else if (target.verdict == null) {
      problems.add(Problem('rests-on-unjudged',
          '${verdict.cell.id} rests on $restsOn, which has no verdict'));
    } else {
      final int? rule = target.rule;
      if (rule != null && world.rules[rule].restsOn.isNotEmpty) {
        problems.add(Problem('rests-on-unjudged',
            '${verdict.cell.id} rests on $restsOn, which rests on another cell'));
      }
    }
  }

  for (int i = 0; i < world.rules.length; i++) {
    final Rule rule = world.rules[i];
    if (rule.verdict == Verdict.argued && rule.restsOn.isEmpty) {
      problems.add(Problem('argued-no-rests-on',
          'verdicts[$i] (${_describe(rule.at)}) is argued and names no rests_on'));
    }
    final String? roadmap = rule.roadmap;
    if (rule.verdict == Verdict.todo &&
        roadmap != null &&
        !(roadmapText?.contains(roadmap) ?? false)) {
      problems.add(Problem('todo-no-roadmap',
          'verdicts[$i] names "$roadmap", which the roadmap does not contain'));
    }
  }

  final Set<String> runIds = placement.rowsByCellId.keys.toSet();
  final List<ArtifactReport> artifactReports = <ArtifactReport>[];
  if (source != null && artifacts != null) {
    final Set<String> files = <String>{
      for (final Map<String, String> row in artifacts)
        if (row[source.value] != null) row[source.value]!,
    };
    for (final String file in files) {
      final List<Cell> shipping = <Cell>[
        for (final Cell cell in cells)
          if (fileOf(cell) == file) cell,
      ];
      final List<String> loading = <String>{
        for (final Cell cell in shipping) ...?placement.rowsByCellId[cell.id],
      }.toList();
      String? roadmap;
      if (loading.isEmpty) {
        for (final CellVerdict verdict in verdicts) {
          final int? rule = verdict.rule;
          if (rule != null && verdict.verdict == Verdict.todo && fileOf(verdict.cell) == file) {
            roadmap = world.rules[rule].roadmap;
            break;
          }
        }
      }
      artifactReports.add(ArtifactReport(file, loading, shipping.length, roadmap));
    }
  }
  final List<IndependentReport> independents = <IndependentReport>[];
  for (final Independent claim in world.independent) {
    final World without = World(
      world.name,
      world.factors,
      world.never,
      <Independent>[
        for (final Independent other in world.independent)
          if (!identical(other, claim)) other,
      ],
      world.allCombinations,
      world.rules,
      world.view,
      artifacts: world.artifacts,
      slowdowns: world.slowdowns,
    );
    final Coverage bare = Coverage(without, cells, runIds);
    independents.add(IndependentReport(claim.factors, claim.why, <String>[
      for (final CellVerdict verdict in verdicts)
        if (verdict.verdict == Verdict.covered && !bare.covered(verdict.cell)) verdict.cell.id,
    ]));
  }
  return WorldReport(world, combinations(world).length, verdicts, problems,
      artifacts: artifactReports, independents: independents);
}

/// The summary of a world's report, such as
/// `web: 180 combinations, 144 exist: tested 7, todo 110`.
String reportSummary(WorldReport report) {
  final Map<Verdict?, int> counts = <Verdict?, int>{};
  for (final CellVerdict verdict in report.verdicts) {
    counts[verdict.verdict] = (counts[verdict.verdict] ?? 0) + 1;
  }
  final List<String> parts = <String>[
    for (final Verdict verdict in Verdict.values)
      if ((counts[verdict] ?? 0) > 0) '${verdict.name} ${counts[verdict]}',
  ];
  final int unjudged = counts[null] ?? 0;
  if (unjudged > 0) {
    parts.add('no verdict $unjudged');
  }
  final String tail = parts.isEmpty ? '' : ': ${parts.join(', ')}';
  return '${report.world.name}: ${report.combinations} combinations, '
      '${report.verdicts.length} exist$tail';
}

/// The `by-unlisted` problems of [cell]: for each factor with a `listed` card
/// the cell falls in, a value that card does not list. A card [listedWords]
/// gives no words for is skipped, as is every factor when it is not given.
List<Problem> _unlistedValues(
  World world,
  Cell cell,
  List<String>? Function(String card)? listedWords,
) {
  final List<Problem> found = <Problem>[];
  if (listedWords == null) {
    return found;
  }
  for (final Factor factor in world.factors) {
    final String? card = cardNameFor(factor, cell.value);
    if (card == null) {
      continue;
    }
    final List<String>? words = listedWords(card);
    if (words == null) {
      continue;
    }
    final String value = cell.value(factor.name);
    if (!words.contains(value.toLowerCase())) {
      found.add(Problem('by-unlisted',
          '${cell.id}: ${factor.name} $value is not in the card "$card", which lists ${words.join(', ')}'));
    }
  }
  return found;
}

String _pairText(Cell cell, (int, int) pair) {
  final Factor f = cell.world.factors[pair.$1];
  final Factor g = cell.world.factors[pair.$2];
  return '${f.name}=${cell.values[pair.$1]} with ${g.name}=${cell.values[pair.$2]}';
}

/// The index of the first rule of [world] that holds on [cell], or null.
int? _firstHolding(World world, Cell cell) {
  for (int i = 0; i < world.rules.length; i++) {
    if (world.rules[i].at.holds(cell)) {
      return i;
    }
  }
  return null;
}

Cell _swap(Cell cell, Map<String, String> restsOn) {
  return Cell(cell.world, <String>[
    for (int i = 0; i < cell.values.length; i++)
      restsOn[cell.world.factors[i].name] ?? cell.values[i],
  ]);
}

String _describe(Region region) => region.at.entries
    .map((MapEntry<String, Set<String>> e) => '${e.key}=${e.value.join('|')}')
    .join(', ');
