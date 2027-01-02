/// The rows jobs of a model: one whole job per class, grant and walk, written
/// with the id, the `needs`, the `if`, the permissions and the matrix the plan
/// table (`tool/support.plan.json`) names.
library;

import 'package:yaml/yaml.dart';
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
    this.needsKey = false,
  });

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
List<RowJob> rowJobsOf(List<RunRow> rows, {bool virtualMacs = false, RoadRule road = const RoadRule()}) {
  // With the switch on, a row that a machine with an encrypted image runs needs the
  // key in every run that takes it, as a row that boots such a machine itself does:
  // a run without the key leaves its job out, and never moves it to a hosted Mac.
  bool needs(RunRow row) =>
      row.needsKey || (virtualMacs && (row.virtualMac?.secret ?? false));
  final Map<String, List<RunRow>> groups = <String, List<RunRow>>{};
  final Map<String, RunRow> first = <String, RunRow>{};
  for (final RunRow row in rows) {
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
    final List<String> bases = <String>[
      if (isRarerClass(sample.rowClass))
        for (final bool kind in <bool>[if (!keeps) false, true])
          rowJobId(RowClass.base, sample.grant, false,
              onForks: sample.onForks, keepsUnread: kind, needsKey: needs(sample)),
    ].where(groups.containsKey).toList();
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
    ...job.grant,
  };
  return <String, String>{for (final String k in all.keys.toList()..sort()) k: all[k]!};
}

/// The environment whose approval holds the jobs of the strangers' workflow.
const String strangersEnvironment = 'strangers';

/// Which rows the strangers' workflow leaves out (`data/strangers_rows.yml`): a
/// row whose keys all hold [when] and do not all hold [unless]. With no [when] it
/// leaves out none.
class RoadRule {
  /// Creates a rule.
  const RoadRule({
    this.when = const <String, String>{},
    this.unless = const <String, String>{},
  });

  /// Reads the file's text. Throws a [FormatException] for another shape.
  factory RoadRule.parse(String yamlText) {
    final Object? root = loadYaml(yamlText);
    final Object? rule = root is YamlMap ? root['leave_out'] : null;
    Map<String, String> words(Object? map) {
      if (map is! YamlMap) {
        throw const FormatException(
            'strangers_rows: leave_out holds the maps when and unless');
      }
      return <String, String>{
        for (final MapEntry<Object?, Object?> e in map.entries)
          '${e.key}': '${e.value}',
      };
    }

    if (rule is! YamlMap) {
      throw const FormatException('strangers_rows: holds leave_out');
    }
    return RoadRule(when: words(rule['when']), unless: words(rule['unless']));
  }

  /// The keys a left-out row holds.
  final Map<String, String> when;

  /// The keys that keep such a row in.
  final Map<String, String> unless;

  /// Whether [row] is left out.
  bool leaves(RunRow row) =>
      when.isNotEmpty &&
      when.entries.every((MapEntry<String, String> e) => row.keys[e.key] == e.value) &&
      !(unless.isNotEmpty &&
          unless.entries.every((MapEntry<String, String> e) => row.keys[e.key] == e.value));
}

/// The jobs of the strangers' workflow among [jobs]: those whose rows need the
/// image key and no grant that writes, since a fork's token only reads.
/// A row [road] leaves out is not there, and a job of such rows alone.
List<RowJob> strangersJobsOf(List<RowJob> jobs, [RoadRule road = const RoadRule()]) => <RowJob>[
      for (final RowJob job in jobs)
        if (job.needsKey && !job.sameRepository)
          if (!job.rows.every(road.leaves))
            RowJob(
              id: job.id,
              rowClass: job.rowClass,
              grant: job.grant,
              waitsFor: job.waitsFor,
              oneAtATime: job.oneAtATime,
              rows: <RunRow>[
                for (final RunRow row in job.rows)
                  if (!road.leaves(row)) row,
              ],
              stage: job.stage,
              stageWait: job.stageWait,
              grantWhy: job.grantWhy,
              onForks: job.onForks,
              keepsUnread: job.keepsUnread,
              needsKey: job.needsKey,
            ),
    ];

/// The text of every rows job, each at two spaces (the job level of a workflow
/// under `jobs:`), with [steps] written under each job's `steps:` unchanged.
/// [steps] holds the steps at column 0; each line gets six spaces.
String rowJobsText(List<RowJob> jobs, String steps, {String? environment}) {
  final StringBuffer out = StringBuffer();
  for (final RowJob job in jobs) {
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
    out.writeln('    steps:');
    for (final String line in steps.split('\n')) {
      if (line.isNotEmpty) {
        out.writeln('      $line');
      }
    }
  }
  return out.toString();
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

/// The matrix lines of the rows of one check, as the release workflow's job
/// takes them under `matrix: include:`: the fields of the checks' rows, with
/// `cache: off`, since a release builds from nothing.
String releaseRowsText(List<RunRow> rows) => <String>[
      for (final RunRow row in rows)
        '- { ${_matrixFields(row, release: true).join(', ')} }\n',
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

/// The plan table of [jobs], as the JSON contract `tool/support.plan.json`
/// states: one object with `jobs`, each job's id, class, whether its rows keep or
/// drop the unread files, how many of its rows each runner label takes, grant,
/// waits, and whether it is run only for a same-repository run. A model whose
/// [virtualMacs] is on says so at the top, as the switch a run reads.
/// What the plan table says of the rows of [job] that the strangers' workflow
/// leaves out, and of a job it has none of.
String _leftOut(RowJob job, RoadRule road) {
  if (!job.needsKey || job.sameRepository) {
    return '';
  }
  final int left = job.rows.where(road.leaves).length;
  if (left == 0) {
    return '';
  }
  return '"strangers_left_out": $left, ${left == job.rows.length ? '"strangers": false, ' : ''}';
}

String planTableJson(List<RowJob> jobs, {bool virtualMacs = false, RoadRule road = const RoadRule()}) {
  final StringBuffer out = StringBuffer(
      '{\n${virtualMacs ? '  "virtual_macs": true,\n' : ''}  "jobs": [\n');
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
        '${job.needsKey ? '"needs_key": true, ' : ''}'
        '${_leftOut(job, road)}'
        '"one_at_a_time": ${job.oneAtATime}}');
    out.write(i == jobs.length - 1 ? '\n' : ',\n');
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
