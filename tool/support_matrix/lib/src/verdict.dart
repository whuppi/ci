/// Judges every existing cell of a world.
library;

import 'artefacts.dart';
import 'coverage.dart';
import 'lock.dart';
import 'rows.dart';
import 'space.dart';
import 'types.dart';

/// The problems of two ranges that an argued verdict's `by` puts side by side,
/// for a cell whose range the `by` changes.
typedef RangeCheck = List<Problem> Function(String range, String other);


/// Gives each existing cell of [world] a verdict and collects what is wrong.
///
/// A cell is `run` when a row sits on it, `covered` when run cells show all
/// its counted value pairs, else it takes the first rule whose region holds.
/// [rows] are the derived rows; those on the world's cells are its run cells.
/// [roadmapText] is the text a `todo` rule's `roadmap` must occur in.
WorldReport judge(
  World world,
  List<RunRow> rows,
  String? roadmapText, {
  RangeCheck? compareRanges,
  List<Map<String, String>>? artefacts,
  List<String>? Function(String card)? listedWords,
}) {
  final List<Cell> cells = existing(world);
  final Placement placement = placeRuns(world, rows);
  final Coverage coverage =
      Coverage(world, cells, placement.rowsByCellId.keys.toSet());
  final ArtefactSource? source = world.artefacts;
  String? fileOf(Cell cell) =>
      source == null || artefacts == null ? null : shippedFileOf(source, artefacts, cell.value);
  final Set<String> runFiles = <String>{
    for (final Cell cell in cells)
      if (placement.rowsByCellId.containsKey(cell.id) && fileOf(cell) != null) fileOf(cell)!,
  };

  final List<Problem> problems = <Problem>[
    ...placement.problems,
    ...coverage.groupProblems(),
  ];

  final List<Verdict> verdicts = <Verdict>[];
  final Set<int> used = <int>{};
  final Set<String> compared = <String>{};
  for (final Cell cell in cells) {
    final List<String>? onCell = placement.rowsByCellId[cell.id];
    if (onCell != null) {
      // A row on a cell that an argued rule with `by` judges samples that
      // rule: the rule is used, so it is not stale.
      final int? first = _firstHolding(world, cell);
      final bool sampled = first != null &&
          world.rules[first].proof == Proof.argued &&
          world.rules[first].by.isNotEmpty;
      if (first != null && sampled) {
        used.add(first);
      }
      verdicts.add(Verdict(cell, Proof.run, null, onCell, null,
          sampled: sampled));
      continue;
    }
    final String? file = fileOf(cell);
    if (coverage.covered(cell) && (file == null || runFiles.contains(file))) {
      verdicts.add(Verdict(cell, Proof.covered, null, const <String>[], null));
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
      verdicts.add(Verdict(cell, null, null, const <String>[], null));
      problems.add(Problem('no-verdict', '${cell.id} has no verdict'));
      continue;
    }
    used.add(index);
    final Rule rule = world.rules[index];
    if (rule.proof == Proof.upstream || rule.proof == Proof.argued) {
      problems.addAll(_unlistedValues(world, cell, listedWords));
    }
    if (rule.by.isEmpty) {
      verdicts.add(Verdict(cell, rule.proof, index, const <String>[], null));
      continue;
    }
    final Set<int> swapped = <int>{
      for (int i = 0; i < cell.values.length; i++)
        if (rule.by.containsKey(world.factors[i].name) &&
            rule.by[world.factors[i].name] != cell.values[i])
          i,
    };
    final List<(int, int)> unseen =
        rule.proof == Proof.argued ? coverage.unseen(cell) : const <(int, int)>[];
    for (final (int, int) pair in unseen) {
      if (!swapped.contains(pair.$1) && !swapped.contains(pair.$2)) {
        problems.add(Problem('by-leaves-pairs',
            '${cell.id} rests on ${_swap(cell, rule.by).id} and leaves '
            '${_pairText(cell, pair)} unseen; the by swaps neither factor'));
      }
    }
    if (rule.proof == Proof.argued) {
      final Cell argued = _swap(cell, rule.by);
      final String? there = fileOf(argued);
      if (file != null && there != null && file != there) {
        problems.add(Problem('by-other-artefact',
            '${cell.id} rests on ${argued.id}, which ships $there, not $file'));
      }
    }
    if (rule.proof == Proof.argued && compareRanges != null) {
      final Cell target = _swap(cell, rule.by);
      for (final Factor factor in world.factors) {
        final String? here = rangeNameFor(factor, cell.value);
        final String? there = rangeNameFor(factor, target.value);
        if (here != null && there != null && here != there && compared.add('$here|$there')) {
          problems.addAll(compareRanges(here, there));
        }
      }
    }
    verdicts.add(Verdict(cell, rule.proof, index, const <String>[],
        _swap(cell, rule.by).id,
        unseen: <String>[for (final (int, int) pair in unseen) _pairText(cell, pair)]));
  }

  for (int i = 0; i < world.rules.length; i++) {
    if (!used.contains(i)) {
      problems.add(Problem('stale-rule',
          'verdicts[$i] (${_describe(world.rules[i].at)}) judges no cell'));
    }
  }

  final Map<String, Verdict> byId = <String, Verdict>{
    for (final Verdict verdict in verdicts) verdict.cell.id: verdict,
  };
  for (final Verdict verdict in verdicts) {
    final String? by = verdict.by;
    if (by == null) {
      continue;
    }
    final Verdict? target = byId[by];
    if (target == null) {
      problems.add(Problem('by-missing',
          '${verdict.cell.id} rests on $by, which does not exist'));
    } else if (target.proof == null) {
      problems.add(Problem('by-unjudged',
          '${verdict.cell.id} rests on $by, which has no verdict'));
    } else {
      final int? rule = target.rule;
      if (rule != null && world.rules[rule].by.isNotEmpty) {
        problems.add(Problem('by-unjudged',
            '${verdict.cell.id} rests on $by, which rests on another cell'));
      }
    }
  }

  for (int i = 0; i < world.rules.length; i++) {
    final Rule rule = world.rules[i];
    if (rule.proof == Proof.argued && rule.by.isEmpty) {
      problems.add(Problem('argued-no-by',
          'verdicts[$i] (${_describe(rule.at)}) is argued and names no by'));
    }
    final String? roadmap = rule.roadmap;
    if (rule.proof == Proof.todo &&
        roadmap != null &&
        !(roadmapText?.contains(roadmap) ?? false)) {
      problems.add(Problem('todo-no-roadmap',
          'verdicts[$i] names "$roadmap", which the roadmap does not contain'));
    }
  }

  final Set<String> runIds = placement.rowsByCellId.keys.toSet();
  final List<ArtefactReport> artefactReports = <ArtefactReport>[];
  if (source != null && artefacts != null) {
    final Set<String> files = <String>{
      for (final Map<String, String> row in artefacts)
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
        for (final Verdict verdict in verdicts) {
          final int? rule = verdict.rule;
          if (rule != null && verdict.proof == Proof.todo && fileOf(verdict.cell) == file) {
            roadmap = world.rules[rule].roadmap;
            break;
          }
        }
      }
      artefactReports.add(ArtefactReport(file, loading, shipping.length, roadmap));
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
      artefacts: world.artefacts,
    );
    final Coverage bare = Coverage(without, cells, runIds);
    independents.add(IndependentReport(claim.factors, claim.why, <String>[
      for (final Verdict verdict in verdicts)
        if (verdict.proof == Proof.covered && !bare.covered(verdict.cell)) verdict.cell.id,
    ]));
  }
  return WorldReport(world, combinations(world).length, verdicts, problems,
      artefacts: artefactReports, independents: independents);
}

/// The summary of a world's report, such as
/// `web: 180 combinations, 144 exist: run 7, todo 110`.
String reportSummary(WorldReport report) {
  final Map<Proof?, int> counts = <Proof?, int>{};
  for (final Verdict verdict in report.verdicts) {
    counts[verdict.proof] = (counts[verdict.proof] ?? 0) + 1;
  }
  final List<String> parts = <String>[
    for (final Proof proof in Proof.values)
      if ((counts[proof] ?? 0) > 0) '${proof.name} ${counts[proof]}',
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

Cell _swap(Cell cell, Map<String, String> by) {
  return Cell(cell.world, <String>[
    for (int i = 0; i < cell.values.length; i++)
      by[cell.world.factors[i].name] ?? cell.values[i],
  ]);
}

String _describe(Region region) => region.at.entries
    .map((MapEntry<String, Set<String>> e) => '${e.key}=${e.value.join('|')}')
    .join(', ');
