/// Renders the support page: every cell with its verdict, its reason and the
/// command that runs it locally, as one HTML file.
library;

import 'generate.dart';
import 'lock.dart';
import 'types.dart';

/// The text of the page up to and including `<body>`.
const String _head = '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Support</title>
<style>
body{font:15px/1.5 system-ui,sans-serif;margin:2rem auto;max-width:76rem;padding:0 1rem;color:#1a1a1a}
h1{font-size:1.6rem}h2{font-size:1.25rem;margin-top:2.5rem;border-bottom:2px solid #1a1a1a;padding-bottom:.2rem}h3{font-size:1rem;margin-top:1.5rem}
table{border-collapse:collapse;width:100%;margin:.5rem 0}th,td{border:1px solid #c9c9c9;padding:.3rem .5rem;text-align:left;vertical-align:top}
th{background:#f2f2f2}code{font:13px/1.4 ui-monospace,monospace}
.v-run{background:#d9f2df}.v-covered{background:#e8f6d0}.v-argued{background:#fff3c4}.v-upstream{background:#e3ecfa}.v-todo{background:#ffe0c2}.v-impossible{background:#e6e6e6}.v-none{background:#f8c9c9}
.count{font-variant-numeric:tabular-nums;text-align:right}details{margin:.5rem 0}summary{cursor:pointer;font-weight:600}
</style>
</head>
<body>
''';

/// The table that says what each verdict means.
const String _meanings = '''<h2>What each verdict means</h2>
<table>
<tr><th>Verdict</th><th>Means</th></tr>
<tr><td class="v-run">run</td><td>a matrix row runs this cell</td></tr>
<tr><td class="v-covered">covered</td><td>no row runs it, but every pair of its values meets in a row that runs</td></tr>
<tr><td class="v-argued">argued</td><td>not run; the reason is written in a rule</td></tr>
<tr><td class="v-upstream">upstream</td><td>the layer below us promises it</td></tr>
<tr><td class="v-todo">todo</td><td>a gap we mean to close; it has a line in the roadmap</td></tr>
<tr><td class="v-impossible">impossible</td><td>it cannot be tested</td></tr>
<tr><td class="v-none">no verdict</td><td>no row, no pair and no rule covers it: an error</td></tr>
</table>
''';

/// The text a text takes inside HTML: the five characters that can open or
/// close markup are replaced by their entities.
String escapeHtml(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#x27;');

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

/// Renders the whole page.
///
/// [problems] are the findings of deriving the rows, generating the blocks
/// and judging the worlds; [reports] hold one report per world of [model], in
/// order. [lock] is null for a model without ranges. Every text that comes
/// from the model or the lock goes through [escapeHtml].
String renderPage(
  Model model,
  Lock? lock,
  List<RunRow> rows,
  List<WorldReport> reports,
  List<Problem> problems,
) {
  final StringBuffer out = StringBuffer(_head);
  out.writeln('<h1>What is supported, and what proves it</h1>');
  _problems(out, problems);
  out.write(_meanings);
  if (lock != null) {
    _ranges(out, lock);
  }
  for (final WorldReport report in reports) {
    _world(out, model, rows, report);
  }
  out.writeln('</body>');
  out.writeln('</html>');
  return out.toString();
}

/// One `<td>` with [text] escaped, in the class [cls] when it is given.
String _td(String text, [String? cls]) =>
    '<td${cls == null ? '' : ' class="$cls"'}>${escapeHtml(text)}</td>';

/// One `<td>` with [text] escaped and set in code.
String _codeTd(String text) => '<td><code>${escapeHtml(text)}</code></td>';

/// One `<th>` row from the escaped [names].
String _headRow(List<String> names) =>
    '<tr>${names.map((String n) => '<th>${escapeHtml(n)}</th>').join()}</tr>';

/// Writes the table of problem counts by kind, or says there is none.
void _problems(StringBuffer out, List<Problem> problems) {
  out.writeln('<h2>Problems</h2>');
  if (problems.isEmpty) {
    out.writeln('<p>None.</p>');
    return;
  }
  final Map<String, int> counts = <String, int>{};
  for (final Problem problem in problems) {
    counts[problem.kind] = (counts[problem.kind] ?? 0) + 1;
  }
  out.writeln('<table>');
  out.writeln(_headRow(<String>['Kind', 'Count']));
  for (final String kind in counts.keys.toList()..sort()) {
    out.writeln('<tr>${_td(kind)}${_td('${counts[kind]}', 'count')}</tr>');
  }
  out.writeln('</table>');
}

/// Writes the table of the lock's ranges.
void _ranges(StringBuffer out, Lock lock) {
  out.writeln('<h2>Ranges</h2>');
  out.writeln('<table>');
  out.writeln(_headRow(<String>[
    'Range',
    'Supported, in the maker\'s words',
    'Floor',
    'Newest',
    'Architectures',
  ]));
  for (final MapEntry<String, RangeFacts> entry in lock.ranges.entries) {
    final RangeFacts facts = entry.value;
    out.writeln('<tr>${_td(entry.key)}${_td(facts.phrase)}'
        '${_td(facts.floor ?? '')}${_td(facts.newest ?? '')}'
        '${_td(facts.arch)}</tr>');
  }
  out.writeln('</table>');
}

/// The cells of a region as `factor=value|value, factor=value`.
String _regionText(Region region) => region.at.entries
    .map((MapEntry<String, Set<String>> e) => '${e.key}=${e.value.join('|')}')
    .join(', ');

/// The capabilities as `key: text` joined by commas.
String _needs(Map<String, String> capabilities) => capabilities.entries
    .map((MapEntry<String, String> e) => '${e.key}: ${e.value}')
    .join(', ');

/// The reason a check's `at` gave to the exclusions the model derives from it.
String _narrowingWhy(Check check) => '${check.name} runs only at '
    '${check.at.entries.map((MapEntry<String, String> e) => '${e.key}=${e.value}').join(', ')}';

/// Writes one world: its summary, rows, rules, exclusions and every cell.
void _world(
  StringBuffer out,
  Model model,
  List<RunRow> rows,
  WorldReport report,
) {
  final World world = report.world;
  out.writeln('<h2>World: ${escapeHtml(world.name)}</h2>');
  out.writeln('<p>${escapeHtml(reportSummary(report))}</p>');

  out.writeln('<h3>Rows</h3>');
  out.writeln('<table>');
  out.writeln(_headRow(<String>['Name', 'Class', 'Runner', 'Command', 'Needs']));
  for (final RunRow row in rows) {
    if (!row.cell.startsWith('${world.name}/')) {
      continue;
    }
    final String command = <String>['make ${row.check}', ...row.args].join(' ');
    out.writeln('<tr>${_td(row.name)}${_td(rowClassName(row.rowClass))}'
        '${_td(row.runner)}${_codeTd(command)}${_td(_needs(row.capabilities))}</tr>');
  }
  out.writeln('</table>');

  if (world.rules.isNotEmpty) {
    final List<int> judged = List<int>.filled(world.rules.length, 0);
    for (final Verdict verdict in report.verdicts) {
      final int? rule = verdict.rule;
      if (rule != null) {
        judged[rule]++;
      }
    }
    out.writeln('<h3>Rules</h3>');
    out.writeln('<table>');
    out.writeln(_headRow(<String>['Rule', 'Where', 'Proof', 'Why', 'Cells']));
    for (int i = 0; i < world.rules.length; i++) {
      final Rule rule = world.rules[i];
      out.writeln('<tr>${_td('${i + 1}')}${_codeTd(_regionText(rule.at))}'
          '${_td(rule.proof.name, 'v-${rule.proof.name}')}${_td(rule.why)}'
          '${_td('${judged[i]}', 'count')}</tr>');
    }
    out.writeln('</table>');
  }

  final Set<String> narrowings = <String>{
    for (final Check check in model.checks.values)
      if (check.at.isNotEmpty) _narrowingWhy(check),
  };
  final List<Never> never = <Never>[
    for (final Never item in world.never)
      if (!narrowings.contains(item.why)) item,
  ];
  if (never.isNotEmpty) {
    out.writeln('<h3>Cannot exist</h3>');
    out.writeln('<table>');
    out.writeln(_headRow(<String>['Where', 'Why']));
    for (final Never item in never) {
      out.writeln('<tr>${_codeTd(_regionText(item.at))}${_td(item.why)}</tr>');
    }
    out.writeln('</table>');
  }

  out.writeln('<details>');
  out.writeln('<summary>All ${report.verdicts.length} cells</summary>');
  out.writeln('<table>');
  out.writeln(_headRow(<String>['Cell', 'Verdict', 'From', 'Run it locally']));
  for (final Verdict verdict in report.verdicts) {
    final Proof? proof = verdict.proof;
    final String verdictCell = proof == null
        ? _td('no verdict', 'v-none')
        : _td(proof.name, 'v-${proof.name}');
    out.writeln('<tr>${_codeTd(verdict.cell.id)}$verdictCell'
        '${_td(_from(world, verdict))}${_codeTd(_command(verdict.cell))}</tr>');
  }
  out.writeln('</table>');
  out.writeln('</details>');
}

/// What a cell's verdict comes from, as text.
String _from(World world, Verdict verdict) {
  switch (verdict.proof) {
    case null:
      return '';
    case Proof.run:
      return verdict.rows.join('; ');
    case Proof.covered:
      return 'every pair of its values meets in a run row';
    default:
      final int? index = verdict.rule;
      if (index == null) {
        return '';
      }
      final String by = verdict.by == null ? '' : ' (rests on ${verdict.by})';
      return 'rule ${index + 1}: ${world.rules[index].why}$by';
  }
}

/// The `make` line that runs [cell] locally.
String _command(Cell cell) {
  final World world = cell.world;
  final StringBuffer make =
      StringBuffer('make ${cell.value(world.checkFactor.name)}');
  for (int i = 0; i < world.factors.length; i++) {
    final Factor factor = world.factors[i];
    final String? arg = factor.arg;
    if (factor.from == FactorSource.free &&
        arg != null &&
        cell.values[i] != factor.values.first.name) {
      make.write(' $arg=${cell.values[i]}');
    }
  }
  return make.toString();
}
