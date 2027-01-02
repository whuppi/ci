/// The rows jobs of a model: one whole job per class, grant and walk, written
/// with the id, the `needs`, the `if`, the permissions and the matrix the plan
/// table (`tool/support.plan.json`) names.
library;

import 'permissions.dart';
import 'package:yaml/yaml.dart';

import 'hardware.dart';
import 'types.dart';

/// One link of a chain of draws: the [k]th of [of], after the link [previous],
/// of the chain whose first link is [chain].
typedef Draw = ({String chain, String? previous, int k, int of});

/// One generated job: the rows of one class, under one grant, walked or
/// staged or neither.
class RowJob {
  /// Creates a job.
  const RowJob({
    required this.id,
    required this.rowClass,
    required this.grant,
    required this.waitsFor,
    required this.oneAtATime,
    required this.rows,
    this.stage,
    this.stageWait,
    this.grantWhy = '',
    this.onForks = false,
    this.keepsUnread = false,
    this.needsKey = false,
    this.draw,
    this.chains = const <String>{},
  });

  /// The link of a chain of draws this job is; null for a job of rows.
  final Draw? draw;

  /// The ids in [waitsFor] that are links of a chain: one that was not needed
  /// is skipped, which is no failure.
  final Set<String> chains;

  /// Whether the rows boot a machine that needs the image key, whatever the
  /// run's switch says: a run without the key leaves the job out.
  final bool needsKey;

  /// Whether the rows keep the files no other row reads (`unread: keep`). They
  /// are the only rows a pull request of such files alone takes, so they are a
  /// job of their own: a plan lists whole jobs.
  final bool keepsUnread;

  /// Whether the rows run on a fork's pull request although the grant writes.
  final bool onForks;

  /// The reasons the rows state for [grant], joined; empty when the job holds
  /// no grant.
  final String grantWhy;

  /// The job id: `rows-<class>`, then `-unread-keep` for the rows that keep the
  /// unread files, then the grant, then `-stage-<value>` for a stage, then
  /// `-one-at-a-time` for a walk.
  final String id;

  /// The value of the staged factor every row of the job runs; null when the
  /// job is no stage.
  final String? stage;

  /// The id of the stage job this job waits for, the stage before it; null for
  /// the first stage and for a job that is no stage.
  final String? stageWait;

  /// The class of every row in the job.
  final RowClass rowClass;

  /// The check's permissions the job holds, scope to level; empty is the default.
  final Map<String, String> grant;

  /// The ids of the jobs whose result this job needs.
  final List<String> waitsFor;

  /// Whether the job runs one machine at a time, through a walk.
  final bool oneAtATime;

  /// The rows the job holds, in table order.
  final List<RunRow> rows;

  /// Whether a granted scope is `write` and the rows do not state they run on a
  /// fork: a fork's token is read-only, so such a job runs only where the run is
  /// not a pull request from a fork.
  bool get sameRepository => !onForks && grant.values.contains('write');
}

/// The classes that run only on a run that names them: a pull request waits
/// for their base job to succeed, any other run goes on whatever it concluded.
bool isRarerClass(RowClass rowClass) => rowClassRarity(rowClass) >= 2;

/// The job id of a row group.
String rowJobId(RowClass rowClass, Map<String, String> grant, bool oneAtATime,
    {String? stage,
    bool onForks = false,
    bool keepsUnread = false,
    bool needsKey = false}) {
  final List<String> scopes = <String>[
    for (final MapEntry<String, String> entry in grant.entries)
      '${entry.key}-${entry.value}',
  ]..sort();
  return <String>[
    'rows-${rowClassName(rowClass)}',
    if (keepsUnread) 'unread-keep',
    ...scopes,
    if (onForks) 'on-forks',
    if (needsKey) 'needs-key',
    if (stage != null) 'stage-$stage',
    if (oneAtATime) 'one-at-a-time',
  ].join('-');
}

/// Whether [row] keeps the unread files.
bool _keepsUnread(RunRow row) => row.keys['unread'] == 'keep';

/// The rows jobs of [rows], in id order. A row group is one job; a rarer
/// class's job waits for the base jobs of the same grant that hold rows. Rows
/// that keep the unread files wait only for the base job of their own kind: a
/// run of those rows alone leaves the other base job out, and a job that waits
/// for one that never runs is skipped, which the gate would let pass.
List<RowJob> rowJobsOf(List<RunRow> rows, {bool virtualMacs = false, bool chained = true}) {
  // With the switch on, a row that a machine with an encrypted image runs needs the
  // key in every run that takes it, as a row that boots such a machine itself does:
  // a run without the key leaves its job out, and never moves it to a hosted Mac.
  bool needs(RunRow row) =>
      row.needsKey || (virtualMacs && (row.virtualMac?.secret ?? false));
  final Map<String, List<RunRow>> groups = <String, List<RunRow>>{};
  final Map<String, RunRow> first = <String, RunRow>{};
  // A drawn row is a chain of jobs of its own; every other row is a line of its
  // class's job. The links of a class are waited for as that class's job is.
  final List<RunRow> drawn = <RunRow>[for (final RunRow r in rows) if (chained && r.draws > 0) r];
  String chainId(RunRow row) => <String>[
        rowJobId(row.rowClass, row.grant, false,
            onForks: row.onForks, keepsUnread: _keepsUnread(row), needsKey: needs(row)),
        'draw',
        _slug(row.name),
      ].join('-');
  List<String> linksOf(String group) => <String>[
        for (final RunRow r in drawn)
          if (rowJobId(r.rowClass, r.grant, false,
                  onForks: r.onForks, keepsUnread: _keepsUnread(r), needsKey: needs(r)) ==
              group)
            for (int k = 1; k <= r.draws; k++) '${chainId(r)}-$k',
      ];
  for (final RunRow row in rows) {
    if (chained && row.draws > 0) {
      continue;
    }
    final String id = rowJobId(row.rowClass, row.grant, row.walked,
        stage: row.stage,
        onForks: row.onForks,
        keepsUnread: _keepsUnread(row),
        needsKey: needs(row));
    groups.putIfAbsent(id, () => <RunRow>[]).add(row);
    first.putIfAbsent(id, () => row);
  }
  final List<RowJob> jobs = <RowJob>[];
  for (final String id in groups.keys) {
    final RunRow sample = first[id]!;
    final bool keeps = _keepsUnread(sample);
    final (List<String> bases, Set<String> links) = _bases(sample, needs(sample), keeps, groups, linksOf);
    final String? previous = sample.stageAfter == null
        ? null
        : rowJobId(sample.rowClass, sample.grant, false,
            stage: sample.stageAfter,
            onForks: sample.onForks,
            keepsUnread: keeps,
            needsKey: needs(sample));
    final String? stageWait = groups.containsKey(previous) ? previous : null;
    final List<String> whys = <String>{
      for (final RunRow row in groups[id]!)
        if (row.grantWhy != null) row.grantWhy!,
    }.toList()
      ..sort();
    jobs.add(RowJob(
      id: id,
      rowClass: sample.rowClass,
      grant: sample.grant,
      onForks: sample.onForks,
      keepsUnread: keeps,
      needsKey: needs(sample),
      waitsFor: <String>[?stageWait, ...bases],
      chains: links,
      oneAtATime: sample.walked,
      rows: groups[id]!,
      stage: sample.stage,
      stageWait: stageWait,
      grantWhy: whys.join('; '),
    ));
  }
  for (final RunRow row in drawn) {
    final bool keeps = _keepsUnread(row);
    final (List<String> bases, Set<String> links) = _bases(row, needs(row), keeps, groups, linksOf);
    for (int k = 1; k <= row.draws; k++) {
      final String first = '${chainId(row)}-1';
      final String? previous = k == 1 ? null : '${chainId(row)}-${k - 1}';
      jobs.add(RowJob(
        id: '${chainId(row)}-$k',
        rowClass: row.rowClass,
        grant: row.grant,
        onForks: row.onForks,
        keepsUnread: keeps,
        needsKey: needs(row),
        waitsFor: previous == null ? bases : <String>[previous],
        chains: previous == null ? links : <String>{previous},
        oneAtATime: false,
        rows: <RunRow>[row],
        grantWhy: row.grantWhy ?? '',
        draw: (chain: first, previous: previous, k: k, of: row.draws),
      ));
    }
  }
  jobs.sort((RowJob a, RowJob b) => a.id.compareTo(b.id));
  return jobs;
}

/// The jobs and the chain links of the base class a rarer class waits for, for
/// the kind of [sample].
(List<String>, Set<String>) _bases(RunRow sample, bool needsKey, bool keeps,
    Map<String, List<RunRow>> groups, List<String> Function(String) linksOf) {
  if (!isRarerClass(sample.rowClass)) {
    return (<String>[], <String>{});
  }
  final List<String> ids = <String>[];
  final Set<String> links = <String>{};
  for (final bool kind in <bool>[if (!keeps) false, true]) {
    final String group = rowJobId(RowClass.base, sample.grant, false,
        onForks: sample.onForks, keepsUnread: kind, needsKey: needsKey);
    if (groups.containsKey(group)) {
      ids.add(group);
    }
    final List<String> more = linksOf(group);
    ids.addAll(more);
    links.addAll(more);
  }
  return (ids, links);
}

/// A row's name as part of a job id.
String _slug(String name) =>
    name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');

/// The `if` of a rows job: its own id is in the plan's list, and every job it
/// waits for concluded as the run's kind requires.
String ifOf(RowJob job) {
  final StringBuffer text = StringBuffer(
      "\${{ !cancelled() && contains(fromJSON(needs.plan.outputs.jobs), '${job.id}')");
  final Draw? draw = job.draw;
  if (draw != null && draw.previous != null) {
    // Another draw only when the one before it gave its runner back. The
    // result is read first: a cancelled draw hands out outputs too.
    text.write(" && needs.${draw.previous}.result == 'success' && needs.${draw.previous}.outputs.gave_back == 'true'");
    return '$text }}';
  }
  for (final String wait in job.waitsFor) {
    final String passed = job.chains.contains(wait)
        ? "(needs.$wait.result == 'success' || needs.$wait.result == 'skipped')"
        : "needs.$wait.result == 'success'";
    if (wait != job.stageWait && isRarerClass(job.rowClass)) {
      text.write(" && (github.event_name == 'pull_request' && "
          "$passed || github.event_name != 'pull_request' && "
          "needs.$wait.result != 'cancelled')");
    } else {
      text.write(' && $passed');
    }
  }
  return '$text }}';
}

/// Why every rows job reads the repository: the checkout its row runs in.
const String defaultPermissionsWhy = 'reads the checkout the row runs in';

/// The job's `permissions`: the default `contents: read`, with the grant laid
/// over it, scope by scope in alphabetical order.
Map<String, String> permissionsOf(RowJob job) {
  final Map<String, String> all = <String, String>{
    'contents': defaultContentsLevel,
    ...job.grant,
  };
  return <String, String>{for (final String k in all.keys.toList()..sort()) k: all[k]!};
}

/// The environment whose approval holds the jobs of the strangers' workflow.
const String strangersEnvironment = 'strangers';

/// The jobs of the strangers' workflow among [jobs]: those whose rows need the
/// image key and no grant that writes, since a fork's token only reads.
List<RowJob> strangersJobsOf(List<RowJob> jobs) => <RowJob>[
      for (final RowJob job in jobs)
        if (job.needsKey && !job.sameRepository) job,
    ];

/// The variable of a rows job that holds its row, which the steps read: a job
/// with a matrix sets it from its matrix, and a job without one (a draw of a
/// machine) writes it out, so the steps are one text for both. Not `ROW`, which
/// a make target takes as an argument (`ROW ?= web`) and an environment
/// variable would set.
const String rowVariable = 'CI_ROW';

/// The text of every rows job, each at two spaces (the job level of a workflow
/// under `jobs:`), with [steps] written under each job's `steps:` unchanged.
/// [steps] holds the steps at column 0; each line gets six spaces.
String rowJobsText(List<RowJob> jobs, String steps, {String? environment}) {
  final StringBuffer out = StringBuffer();
  for (final RowJob job in jobs) {
    if (job.draw != null) {
      _drawText(out, job, steps);
      continue;
    }
    out.writeln('  ${job.id}:');
    final bool hasVirtualMac = job.rows.any((RunRow r) => r.virtualMac != null);
    out.writeln(hasVirtualMac
        ? "    name: \${{ matrix.name }}\${{ matrix.virtual_mac && format(' [{0}]', matrix.virtual_mac) || '' }}"
        : '    name: \${{ matrix.name }}');
    out.writeln('    needs: [plan${job.waitsFor.map((String w) => ', $w').join()}]');
    if (environment != null) {
      out.writeln('    environment: $environment');
    }
    out.writeln("    if: ${ifOf(job)}");
    out.writeln('    permissions:');
    for (final MapEntry<String, String> entry in permissionsOf(job).entries) {
      final String why =
          job.grant.containsKey(entry.key) ? job.grantWhy : defaultPermissionsWhy;
      out.writeln('      ${entry.key}: ${entry.value}  # $why');
    }
    out.writeln('    # The contexts reference, "Context availability", has the row');
    out.writeln('    # `jobs.<job_id>.strategy | github, needs, vars, inputs`, so the matrix');
    out.writeln('    # reads the plan\'s runners, at each row\'s own label as a literal index.');
    out.writeln('    strategy:');
    out.writeln('      fail-fast: false');
    if (job.oneAtATime) {
      // One machine at a time is the scarce hosted runner's rule: where every
      // row has one machine and the run uses it, the rule does not hold.
      final Set<String> keys = <String>{
        for (final RunRow r in job.rows) _runnerKey(r),
      };
      final RunRow any = job.rows.first;
      out.writeln(keys.length == 1 && any.virtualMac != null
          ? '      max-parallel: \${{ ${_inMachine(any)} && 8 || 1 }}'
          : '      max-parallel: 1');
    }
    out.writeln('      matrix:');
    out.writeln('        include:');
    for (final RunRow row in job.rows) {
      out.writeln('          - { ${_matrixFields(row).join(', ')} }');
    }
    out.writeln('    runs-on: \${{ matrix.runner }}');
    out.writeln('    timeout-minutes: \${{ matrix.job_timeout_minutes }}');
    out.writeln('    env:');
    out.writeln('      $rowVariable: "\${{ toJSON(matrix) }}"');
    out.writeln('    steps:');
    for (final String line in steps.split('\n')) {
      if (line.isNotEmpty) {
        out.writeln('      $line');
      }
    }
  }
  return out.toString();
}

/// The values a row's JSON holds bare, as the number or truth they are.
const Set<String> _bare = <String>{'needs_key', 'timeout_minutes', 'job_timeout_minutes', 'draw', 'draws'};

/// One link of a chain: a job with no strategy, its name written out, and its
/// row written out in [rowVariable].
void _drawText(StringBuffer out, RowJob job, String steps) {
  final Draw draw = job.draw!;
  final RunRow row = job.rows.single;
  final Map<String, String> fields = <String, String>{
    for (final String field in _matrixFields(row))
      field.substring(0, field.indexOf(': ')): field.substring(field.indexOf(': ') + 2),
  };
  out.writeln('  ${job.id}:');
  out.writeln('    name: "${row.name} [draw ${draw.k} of ${draw.of}]"');
  out.writeln('    needs: [plan${job.waitsFor.map((String w) => ', $w').join()}]');
  out.writeln('    if: ${ifOf(job)}');
  out.writeln('    permissions:');
  for (final MapEntry<String, String> entry in permissionsOf(job).entries) {
    final String why = job.grant.containsKey(entry.key) ? job.grantWhy : defaultPermissionsWhy;
    out.writeln('      ${entry.key}: ${entry.value}  # $why');
  }
  String unquoted(String value) =>
      value.length > 1 && value.startsWith('"') && value.endsWith('"') ? value.substring(1, value.length - 1) : value;
  out.writeln('    runs-on: ${unquoted(fields['runner']!)}');
  out.writeln('    timeout-minutes: ${unquoted(fields['job_timeout_minutes']!)}');
  out.writeln('    outputs:');
  out.writeln('      gave_back: \${{ steps.row.outputs.gave-back }}');
  out.writeln('      found: \${{ steps.row.outputs.found }}');
  // A value keeps the type a matrix gives it: a truth or a number stays bare,
  // since an expression reads the text "false" as true.
  String held(String key, String value) {
    if (_bare.contains(key)) {
      return unquoted(value);
    }
    return value.startsWith('"') || value == 'true' || value == 'false' || int.tryParse(value) != null
        ? value
        : '"$value"';
  }
  final List<String> json = <String>[
    for (final MapEntry<String, String> e in fields.entries) '"${e.key}": ${held(e.key, e.value)}',
    '"draw": ${draw.k}',
    '"draws": ${draw.of}',
    if (draw.previous != null) '"found": "\${{ needs.${draw.previous}.outputs.found }}"',
  ];
  // A key a model writes with no quotes, true or false, stays one.
  out.writeln('    env:');
  out.writeln('      $rowVariable: |');
  out.writeln('        {${json.join(', ')}}');
  out.writeln('    steps:');
  for (final String line in steps.split('\n')) {
    if (line.isNotEmpty) {
      out.writeln('      $line');
    }
  }
}

/// The expression that is true where the run puts [row], one a machine may
/// stand in for, in that machine: the plan answers the row's pair with the
/// machine's host label exactly then, and with the row's own label when not.
/// For an own Mac it answers an array of labels, and an array compared with a
/// text is false in GitHub's expressions (both become numbers, NaN), which is
/// right: the row then runs on the Mac, not in the machine.
String _inMachine(RunRow row) =>
    "fromJSON(needs.plan.outputs.runners)['${_runnerKey(row)}'] == '${row.virtualMac!.host}'";

/// A matrix value that is [there] where the run puts [row] in its machine, else
/// [here]. Both are literals of an expression.
String _either(RunRow row, String there, String here) =>
    '"\${{ ${_inMachine(row)} && $there || $here }}"';

/// The label the row's runner is asked for: the row's own, paired with the
/// machine that may stand in for it.
String _runnerKey(RunRow row) => runnerKeyOf(row);

/// The label [row] asks the plan's runners for: its own, or the pair of it and
/// the machine that may stand in for it.
String runnerKeyOf(RunRow row) {
  final VirtualMac? virtualMac = row.virtualMac;
  return virtualMac == null ? row.runner : '${row.runner}>${virtualMac.machine}';
}

/// The runner labels of the plan step: each row's runner, as its matrix asks
/// for it.
Set<String> runnerKeysOf(List<RowJob> jobs) => <String>{
      for (final RowJob job in jobs)
        for (final RunRow row in job.rows) _runnerKey(row),
    };

/// The matrix lines of the rows of one check, as a job of a workflow the
/// package writes takes them under `matrix: include:`: the fields of the checks'
/// rows, with `cache: off` in a release workflow ([release]), since a release
/// builds from nothing.
String matrixLinesText(List<RunRow> rows, {required bool release}) => <String>[
      for (final RunRow row in rows)
        '- { ${_matrixFields(row, release: release).join(', ')} }\n',
    ].join();

/// The matrix fields of one row, in the order the rows of a workflow have
/// always carried them. The runner is the plan's resolved label, read at the
/// row's own key as a literal index: zizmor's `obfuscation` audit refuses a
/// computed index. A row a machine may stand in for decides its machine, its
/// limit and its `SLOWDOWN` by what the plan says the run uses.
List<String> _matrixFields(RunRow row, {bool release = false}) {
  final VirtualMac? virtualMac = row.virtualMac;
  final String args = row.args.join(' ');
  final Map<String, String> keys = release
      ? <String, String>{...row.keys, 'cache': 'off'}
      : row.keys;
  return <String>[
    'name: "${row.name}"',
    'runner: "\${{ fromJSON(needs.plan.outputs.runners)[\'${_runnerKey(row)}\'] }}"',
    if (virtualMac != null) 'virtual_mac: ${_either(row, "'${virtualMac.machine}'", "''")}',
    // The steps file gives the image key to the rows that say they need it, so a
    // package's file names no machine. A row of a machine says so only in it.
    if (row.needsKey)
      'needs_key: true'
    else if (virtualMac != null && virtualMac.secret)
      'needs_key: ${_either(row, 'true', 'false')}',
    if (row.label != null) 'label: "${row.label}"',
    'make: ${row.check}',
    if (row.args.isNotEmpty)
      virtualMac == null || virtualMac.args.join(' ') == args
          ? 'args: "$args"'
          : 'args: ${_either(row, "'${virtualMac.args.join(' ')}'", "'$args'")}',
    for (final MapEntry<String, String> c in keys.entries)
      '${c.key}: ${scalarOf(c.value)}',
    // What actions/hardware holds the processor against.
    if (!row.hardware.noMust) 'hardware: ${scalarOf(row.hardware.words())}',
    if (row.hardware.prefer case final Hardware wish) 'hardware_prefer: ${scalarOf(wish.words())}',
    if (virtualMac == null) ...<String>[
      'timeout_minutes: ${row.timeoutMinutes}',
      'job_timeout_minutes: ${row.timeoutMinutes + reportMinutes}',
    ] else ...<String>[
      'timeout_minutes: ${_either(row, '${virtualMac.timeoutMinutes}', '${row.timeoutMinutes}')}',
      'job_timeout_minutes: ${_either(row, '${virtualMac.timeoutMinutes + reportMinutes}', '${row.timeoutMinutes + reportMinutes}')}',
    ],
    if (row.hung != null) 'hung: ${row.hung}',
    'class: ${rowClassName(row.rowClass)}',
  ];
}

/// [value] as a YAML scalar of a generated line: `true` and `false` as they
/// are, every other text in quotes, so a version such as `37.0` stays text.
String scalarOf(String value) =>
    value == 'true' || value == 'false' ? value : '"$value"';

/// Whether [steps], a `row_steps` file, has a step of id `row` that runs
/// `actions/row`: a drawn row's job reads what its draw did from that step's
/// outputs, and with none the gate cannot tell that the row ran.
bool rowStepRunsTheRow(String steps) {
  final Object? read;
  try {
    read = loadYaml(steps);
  } on YamlException {
    return false;
  }
  final RegExp action = RegExp(r'(?:^|/)actions/row(?:@|$)');
  return read is YamlList &&
      read.any((Object? step) =>
          step is YamlMap && step['id'] == 'row' && action.hasMatch('${step['uses'] ?? ''}'));
}

/// The plan table of [jobs], as the JSON contract `tool/support.plan.json`
/// states: one object with `jobs`, each job's id, class, whether its rows keep or
/// drop the unread files, how many of its rows each runner label takes, grant,
/// waits, and whether it is run only for a same-repository run. A model whose
/// [virtualMacs] is on says so at the top, as the switch a run reads.
String planTableJson(List<RowJob> jobs, {bool virtualMacs = false, List<RowJob> strangers = const <RowJob>[]}) {
  // The strangers' workflow is never drawn, so a job of it may be one the checks
  // hold only as chains: it is in the table for that workflow alone.
  final Set<String> ids = <String>{for (final RowJob j in jobs) j.id};
  final List<RowJob> all = <RowJob>[...jobs, for (final RowJob j in strangers) if (!ids.contains(j.id)) j];
  final StringBuffer out = StringBuffer(
      '{\n${virtualMacs ? '  "virtual_macs": true,\n' : ''}  "jobs": [\n');
  for (int i = 0; i < all.length; i++) {
    final RowJob job = all[i];
    final List<String> grant = <String>[
      for (final String k in job.grant.keys.toList()..sort()) '"$k: ${job.grant[k]}"',
    ];
    final Draw? draw = job.draw;
    // A chain takes one runner at a time: its first link counts it.
    final Map<String, int> runners = <String, int>{};
    for (final RunRow row in (draw?.k ?? 1) == 1 ? job.rows : const <RunRow>[]) {
      runners[row.runner] = (runners[row.runner] ?? 0) + 1;
    }
    final String counts = <String>[
      for (final String k in runners.keys.toList()..sort()) '"$k": ${runners[k]}',
    ].join(', ');
    final String stage = job.stage == null ? 'null' : '"${job.stage}"';
    out.write('    {"id": "${job.id}", "class": "${rowClassName(job.rowClass)}", '
        '"unread": "${job.keepsUnread ? 'keep' : 'drop'}", '
        '"runners": {$counts}, "grant": [${grant.join(', ')}], "stage": $stage, "waits_for": '
        '[${job.waitsFor.map((String w) => '"$w"').join(', ')}], '
        '"same_repository": ${job.sameRepository}, '
        '${job.needsKey ? '"needs_key": true, ' : ''}'
        '${draw == null ? '' : '"draw": {"chain": "${draw.chain}", "k": ${draw.k}, "of": ${draw.of}}, '}'
        '${i < jobs.length ? '' : '"strangers_only": true, '}'
        '"one_at_a_time": ${job.oneAtATime}}');
    out.write(i == all.length - 1 ? '\n' : ',\n');
  }
  out.write('  ]\n}\n');
  return out.toString();
}

/// One line for each reason a row of a claimed label runs on the hosted runner
/// alone, with how many rows it holds there.
List<String> hostedNotices(List<RunRow> rows) {
  final Map<String, int> counts = <String, int>{};
  for (final RunRow row in rows) {
    final String? why = row.noVirtualMacWhy;
    if (why != null) {
      counts[why] = (counts[why] ?? 0) + 1;
    }
  }
  return <String>[
    for (final MapEntry<String, int> e in counts.entries)
      '${e.value} ${e.value == 1 ? 'row needs' : 'rows need'} the hosted runner: ${e.key}',
  ];
}
