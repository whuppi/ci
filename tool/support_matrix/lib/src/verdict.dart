/// Judges every existing cell of a world.
library;

import 'coverage.dart';
import 'rows.dart';
import 'space.dart';
import 'types.dart';

/// Gives each existing cell of [world] a verdict and collects what is wrong.
///
/// A cell is `run` when a row sits on it, `covered` when run cells show all
/// its counted value pairs, else it takes the first rule whose region holds.
/// [rows] are the derived rows; those on the world's cells are its run cells.
/// [roadmapText] is the text a `todo` rule's `roadmap` must occur in.
WorldReport judge(World world, List<RunRow> rows, String? roadmapText) {
  final List<Cell> cells = existing(world);
  final Placement placement = placeRuns(world, rows);
  final Coverage coverage =
      Coverage(world, cells, placement.rowsByCellId.keys.toSet());

  final List<Problem> problems = <Problem>[
    ...placement.problems,
    ...coverage.groupProblems(),
  ];

  final List<Verdict> verdicts = <Verdict>[];
  final Set<int> used = <int>{};
  for (final Cell cell in cells) {
    final List<String>? onCell = placement.rowsByCellId[cell.id];
    if (onCell != null) {
      verdicts.add(Verdict(cell, Proof.run, null, onCell, null));
      continue;
    }
    if (coverage.covered(cell)) {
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
    verdicts.add(Verdict(cell, rule.proof, index, const <String>[],
        rule.by.isEmpty ? null : _swap(cell, rule.by).id));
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
    final String? roadmap = rule.roadmap;
    if (rule.proof == Proof.todo &&
        roadmap != null &&
        !(roadmapText?.contains(roadmap) ?? false)) {
      problems.add(Problem('todo-no-roadmap',
          'verdicts[$i] names "$roadmap", which the roadmap does not contain'));
    }
  }

  return WorldReport(world, combinations(world).length, verdicts, problems);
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

Cell _swap(Cell cell, Map<String, String> by) {
  return Cell(cell.world, <String>[
    for (int i = 0; i < cell.values.length; i++)
      by[cell.world.factors[i].name] ?? cell.values[i],
  ]);
}

String _describe(Region region) => region.at.entries
    .map((MapEntry<String, Set<String>> e) => '${e.key}=${e.value.join('|')}')
    .join(', ');
