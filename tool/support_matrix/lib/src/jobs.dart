/// The rows jobs of a model: one whole job per class, grant and walk, written
/// with the id, the `needs`, the `if`, the permissions and the matrix the plan
/// table (`tool/support.plan.json`) names.
library;

import 'dart:convert';

import 'permissions.dart';
import 'types.dart';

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
  });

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
    {String? stage, bool onForks = false, bool keepsUnread = false}) {
  final List<String> scopes = <String>[
    for (final MapEntry<String, String> entry in grant.entries)
      '${entry.key}-${entry.value}',
  ]..sort();
  return <String>[
    'rows-${rowClassName(rowClass)}',
    if (keepsUnread) 'unread-keep',
    ...scopes,
    if (onForks) 'on-forks',
    if (stage != null) 'stage-$stage',
    if (oneAtATime) 'one-at-a-time',
  ].join('-');
}

/// Whether [row] keeps the unread files.
bool _keepsUnread(RunRow row) => row.keys['unread'] == 'keep';

/// What follows a row's name in the name of its virtual machine's job, where
/// the row's own runner comes first ([StandInUse.fallback]). The scripts that
/// pair the two jobs of a row read the same mark.
const String standInMark = ' [VM]';

/// What follows a row's name in the name of the job on its own runner, where
/// the virtual machine's job is the row ([StandInUse.both]).
const String ownRunnerMark = ' [hosted]';

/// The row field that says which job of a pair a row is. `hosted` is the job on
/// the row's own runner, which may never get a machine; `vm` the machine's job
/// that waits for it and claims the row; `vm-required` the machine's job that
/// always runs the row.
const String machineField = 'machine';

/// The row field of a pair's marked row: the name of the row it pairs with.
const String pairField = 'pair';

/// Whether [row] is the job of a pair on the row's own runner, which may never
/// get a machine.
bool isPairFirst(RunRow row) => row.keys[machineField] == 'hosted';

/// Whether [row] is the job of a pair whose name is the row's own: the other
/// job carries a mark after that name, and names this one in its `pair`.
bool isPairBase(RunRow row) =>
    row.keys.containsKey(machineField) && !row.keys.containsKey(pairField);

/// [rows] with the virtual machine of each row's runner written in, from
/// [runners]. The machine's row is on the machine's runner, with the machine's
/// keys beside the row's own and the machine's minutes on its limit. What a
/// row of a runner with a `vm` becomes is the machine's `use`:
///
/// - [StandInUse.fallback]: two rows, itself on its own runner and the
///   machine's row, named with [standInMark]. One of the two jobs runs it.
/// - [StandInUse.always]: the machine's row alone, under the row's name.
/// - [StandInUse.both]: two rows, the machine's under the row's name, which
///   always runs, and the row on its own runner, named with [ownRunnerMark],
///   which runs too when it gets a machine.
///
/// A walk row and a staged row get the machine's row alone whatever the use: a
/// walk runs one machine at a time, and the stages of a cell group hand files
/// on, so each needs one kind of machine.
///
/// A row of a check that states `vm: false` ([checks]) stays as it is, on its
/// own runner alone, whatever the use and walked or not: a row that exists
/// runs somewhere, so under [StandInUse.always] it is the one row of its
/// runner that still asks for the runner's own machine ([keptOnOwnRunner]).
List<RunRow> withStandIns(List<RunRow> rows, Map<String, Runner> runners,
    [Map<String, Check> checks = const <String, Check>{}]) {
  final List<RunRow> out = <RunRow>[];
  for (final RunRow row in rows) {
    final StandIn? vm = runners[row.runner]?.vm;
    if (vm == null || checks[row.check]?.noVmWhy != null) {
      out.add(row);
      continue;
    }
    final bool alone =
        vm.use == StandInUse.always || row.walked || row.stage != null;
    RunRow machine(String name, Map<String, String> fields) => _copy(row,
        name: name,
        runner: vm.runner,
        timeoutMinutes: row.timeoutMinutes + vm.minutes,
        keys: <String, String>{...row.keys, ...vm.keys, ...fields});
    if (alone) {
      out.add(machine(row.name, const <String, String>{}));
    } else if (vm.use == StandInUse.both) {
      out.add(machine(row.name, const <String, String>{machineField: 'vm-required'}));
      out.add(_copy(row,
          name: '${row.name}$ownRunnerMark',
          keys: <String, String>{
            ...row.keys,
            machineField: 'hosted',
            pairField: row.name,
          }));
    } else {
      out.add(_copy(row,
          keys: <String, String>{...row.keys, machineField: 'hosted'}));
      out.add(machine('${row.name}$standInMark',
          <String, String>{machineField: 'vm', pairField: row.name}));
    }
  }
  return out;
}

/// The rows of [rows] that never run in their runner's virtual machine, each
/// with its check's reason: the rows of a check with `vm: false` on a runner
/// with a `vm`, in table order.
List<(RunRow, String)> keptOnOwnRunner(
    List<RunRow> rows, Map<String, Runner> runners, Map<String, Check> checks) => <(RunRow, String)>[
      for (final RunRow row in rows)
        if (runners[row.runner]?.vm != null && checks[row.check]?.noVmWhy != null)
          (row, checks[row.check]!.noVmWhy!),
    ];

/// One line for each check whose rows keep a job on a runner whose `vm` says
/// [StandInUse.always]: the runner's machines are still asked for, by these
/// rows alone, which is worth a reader's notice and is no problem.
List<String> standInNotices(
    List<RunRow> rows, Map<String, Runner> runners, Map<String, Check> checks) {
  final Map<String, int> counts = <String, int>{};
  for (final (RunRow row, String _) in keptOnOwnRunner(rows, runners, checks)) {
    if (runners[row.runner]!.vm!.use == StandInUse.always) {
      final String key = '${row.check}\t${row.runner}';
      counts[key] = (counts[key] ?? 0) + 1;
    }
  }
  return <String>[
    for (final MapEntry<String, int> entry in counts.entries)
      'checks.${entry.key.split('\t').first}: vm: false keeps ${entry.value} of its rows on '
          '${entry.key.split('\t').last}, whose vm says use: always; those rows still need that runner\'s own machines',
  ];
}

RunRow _copy(RunRow row,
        {String? name, String? runner, int? timeoutMinutes, required Map<String, String> keys}) =>
    RunRow(name ?? row.name, row.rowClass, runner ?? row.runner, row.check, row.args,
        keys, timeoutMinutes ?? row.timeoutMinutes, row.cells, row.walked,
        hung: row.hung,
        grant: row.grant,
        grantWhy: row.grantWhy,
        onForks: row.onForks,
        stage: row.stage,
        stageAfter: row.stageAfter);

/// Why a job that holds a pair reads the run: the virtual machine's job asks
/// whether the other job of its pair has started.
const String pairPermissionsWhy = 'a row of two machines asks which of its two jobs runs it';

/// The rows jobs of [rows], in id order. A row group is one job; a rarer
/// class's job waits for the base jobs of the same grant that hold rows. Rows
/// that keep the unread files wait only for the base job of their own kind: a
/// run of those rows alone leaves the other base job out, and a job that waits
/// for one that never runs is skipped, which the gate would let pass.
List<RowJob> rowJobsOf(List<RunRow> rows) {
  final Map<String, List<RunRow>> groups = <String, List<RunRow>>{};
  final Map<String, RunRow> first = <String, RunRow>{};
  for (final RunRow row in rows) {
    final String id = rowJobId(row.rowClass, row.grant, row.walked,
        stage: row.stage, onForks: row.onForks, keepsUnread: _keepsUnread(row));
    groups.putIfAbsent(id, () => <RunRow>[]).add(row);
    first.putIfAbsent(id, () => row);
  }
  final List<RowJob> jobs = <RowJob>[];
  for (final String id in groups.keys) {
    final RunRow sample = first[id]!;
    final bool keeps = _keepsUnread(sample);
    final List<String> bases = <String>[
      if (isRarerClass(sample.rowClass))
        for (final bool kind in <bool>[if (!keeps) false, true])
          rowJobId(RowClass.base, sample.grant, false,
              onForks: sample.onForks, keepsUnread: kind),
    ].where(groups.containsKey).toList();
    final String? previous = sample.stageAfter == null
        ? null
        : rowJobId(sample.rowClass, sample.grant, false,
            stage: sample.stageAfter, onForks: sample.onForks, keepsUnread: keeps);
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
      waitsFor: <String>[?stageWait, ...bases],
      oneAtATime: sample.walked,
      rows: groups[id]!,
      stage: sample.stage,
      stageWait: stageWait,
      grantWhy: whys.join('; '),
    ));
  }
  jobs.sort((RowJob a, RowJob b) => a.id.compareTo(b.id));
  return jobs;
}

/// The `if` of a rows job: its own id is in the plan's list, and every job it
/// waits for concluded as the run's kind requires.
String ifOf(RowJob job) {
  final StringBuffer text = StringBuffer(
      "\${{ !cancelled() && contains(fromJSON(needs.plan.outputs.jobs), '${job.id}')");
  for (final String wait in job.waitsFor) {
    if (wait != job.stageWait && isRarerClass(job.rowClass)) {
      text.write(" && (github.event_name == 'pull_request' && "
          "needs.$wait.result == 'success' || github.event_name != 'pull_request' && "
          "needs.$wait.result != 'cancelled')");
    } else {
      text.write(" && needs.$wait.result == 'success'");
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
    if (job.rows.any(isPairFirst)) 'actions': 'read',
    ...job.grant,
  };
  return <String, String>{for (final String k in all.keys.toList()..sort()) k: all[k]!};
}

/// The text of every rows job, each at two spaces (the job level of a workflow
/// under `jobs:`), with [steps] written under each job's `steps:` unchanged.
/// [steps] holds the steps at column 0; each line gets six spaces.
String rowJobsText(List<RowJob> jobs, String steps) {
  final StringBuffer out = StringBuffer();
  for (final RowJob job in jobs) {
    out.writeln('  ${job.id}:');
    out.writeln('    name: \${{ matrix.name }}');
    out.writeln('    needs: [plan${job.waitsFor.map((String w) => ', $w').join()}]');
    out.writeln("    if: ${ifOf(job)}");
    out.writeln('    permissions:');
    for (final MapEntry<String, String> entry in permissionsOf(job).entries) {
      final String why = job.grant.containsKey(entry.key)
          ? job.grantWhy
          : entry.key == 'actions'
              ? pairPermissionsWhy
              : defaultPermissionsWhy;
      out.writeln('      ${entry.key}: ${entry.value}  # $why');
    }
    out.writeln('    # The contexts reference, "Context availability", has the row');
    out.writeln('    # `jobs.<job_id>.strategy | github, needs, vars, inputs`, so the matrix');
    out.writeln('    # reads the plan\'s runners, at each row\'s own label as a literal index.');
    out.writeln('    strategy:');
    out.writeln('      fail-fast: false');
    if (job.oneAtATime) {
      out.writeln('      max-parallel: 1');
    }
    out.writeln('      matrix:');
    out.writeln('        include:');
    for (final RunRow row in job.rows) {
      out.writeln('          - { ${_matrixFields(row).join(', ')} }');
    }
    out.writeln('    runs-on: \${{ matrix.runner }}');
    if (job.rows.any(isPairFirst)) {
      out.writeln('    # A pair\'s job on the row\'s own runner may never get its machine: the gate judges the');
      out.writeln('    # row by the job that ran it, never by this job\'s result.');
      out.writeln("    continue-on-error: \${{ matrix.$machineField == 'hosted' }}");
    }
    out.writeln('    timeout-minutes: \${{ matrix.job_timeout_minutes }}');
    out.writeln('    steps:');
    for (final String line in steps.split('\n')) {
      if (line.isNotEmpty) {
        out.writeln('      $line');
      }
    }
  }
  return out.toString();
}

/// The matrix fields of one row, in the order the rows of a workflow have
/// always carried them. The runner is the plan's resolved label, read at the
/// row's own label as a literal index: zizmor's `obfuscation` audit refuses a
/// computed index.
List<String> _matrixFields(RunRow row) => <String>[
      'name: "${row.name}"',
      'runner: "\${{ fromJSON(needs.plan.outputs.runners)[\'${row.runner}\'] }}"',
      'make: ${row.check}',
      if (row.args.isNotEmpty) 'args: "${row.args.join(' ')}"',
      for (final MapEntry<String, String> c in row.keys.entries)
        '${c.key}: ${scalarOf(c.value)}',
      'timeout_minutes: ${row.timeoutMinutes}',
      'job_timeout_minutes: ${row.timeoutMinutes + reportMinutes}',
      if (row.hung != null) 'hung: ${row.hung}',
      'class: ${rowClassName(row.rowClass)}',
    ];

/// [value] as a YAML scalar of a generated line: `true` and `false` as they
/// are, every other text in quotes, so a version such as `37.0` stays text.
String scalarOf(String value) =>
    value == 'true' || value == 'false' ? value : '"$value"';

/// The plan table of [jobs], as the JSON contract `tool/support.plan.json`
/// states: one object with `jobs`, each job's id, class, whether its rows keep or
/// drop the unread files, how many of its rows each runner label takes, grant,
/// waits, and whether it is run only for a same-repository run.
String planTableJson(List<RowJob> jobs) {
  final StringBuffer out = StringBuffer('{\n  "jobs": [\n');
  for (int i = 0; i < jobs.length; i++) {
    final RowJob job = jobs[i];
    final List<String> grant = <String>[
      for (final String k in job.grant.keys.toList()..sort()) '"$k: ${job.grant[k]}"',
    ];
    final Map<String, int> runners = <String, int>{};
    for (final RunRow row in job.rows) {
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
        '"pairs": ${jsonEncode(<String>[for (final RunRow row in job.rows) if (isPairBase(row)) row.name])}, '
        '"one_at_a_time": ${job.oneAtATime}}');
    out.write(i == jobs.length - 1 ? '\n' : ',\n');
  }
  out.write('  ]\n}\n');
  return out.toString();
}
