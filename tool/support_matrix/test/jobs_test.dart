import 'package:test/test.dart';

import 'package:support_matrix/src/jobs.dart';
import 'package:support_matrix/src/types.dart';

void main() {
  test('each permission scope carries its own reason, and runs-on reads the matrix', () {
    const RowJob job = RowJob(
      id: 'rows-base-packages-write',
      rowClass: RowClass.base,
      grant: <String, String>{'packages': 'write'},
      waitsFor: <String>[],
      oneAtATime: false,
      rows: <RunRow>[],
      grantWhy: 'it writes the registry cache with the workflow token',
    );
    final String text = rowJobsText(<RowJob>[job], 'steps: []\n');
    expect(
      text,
      contains('    permissions:\n'
          '      contents: read  # reads the checkout the row runs in\n'
          '      packages: write  # it writes the registry cache with the workflow token\n'),
    );
    expect(text, contains('    runs-on: \${{ matrix.runner }}\n'));
    expect(text, isNot(contains('|| matrix.runner')));
    expect(text, isNot(contains('permissions:  #')));
  });

  test('a row reads its runner from the plan at a literal index, and the docs quote is kept', () {
    final RunRow row = RunRow('pkg: Unit (ubuntu-x64)', RowClass.base, 'ubuntu-24.04',
        'test-unit', const <String>[], const <String, String>{}, 20, const <String>['pkg'], false);
    final RowJob job = RowJob(
      id: 'rows-base',
      rowClass: RowClass.base,
      grant: const <String, String>{},
      waitsFor: const <String>[],
      oneAtATime: false,
      rows: <RunRow>[row],
    );
    final String text = rowJobsText(<RowJob>[job], 'steps: []\n');
    expect(
      text,
      contains('          - { name: "pkg: Unit (ubuntu-x64)", '
          "runner: \"\${{ fromJSON(needs.plan.outputs.runners)['ubuntu-24.04'] }}\", "
          'make: test-unit, timeout_minutes: 20, job_timeout_minutes: 24, class: base }\n'),
    );
    expect(
      text,
      contains('    # `jobs.<job_id>.strategy | github, needs, vars, inputs`, so the matrix\n'),
    );
  });

  test('a write grant keeps its rows off a fork unless its check runs them there', () {
    RunRow row(String check, {required bool onForks}) => RunRow(
        'pkg: $check (ubuntu-x64)', RowClass.base, 'ubuntu-24.04', check, const <String>[],
        const <String, String>{}, 20, <String>[check], false,
        grant: const <String, String>{'packages': 'write'},
        grantWhy: 'it writes the registry cache',
        onForks: onForks);
    final List<RowJob> jobs =
        rowJobsOf(<RunRow>[row('a', onForks: false), row('b', onForks: true)]);
    expect(jobs.map((RowJob j) => j.id),
        <String>['rows-base-packages-write', 'rows-base-packages-write-on-forks']);
    expect(jobs.map((RowJob j) => j.sameRepository), <bool>[true, false]);
    expect(planTableJson(jobs), contains('"same_repository": false'));
    expect(rowJobsText(jobs, 'steps: []\n'), contains('      packages: write'));
  });

  group('rows that keep the unread files', () {
    RunRow row(String check, RowClass rowClass, {bool keep = false}) => RunRow(
        'pkg: $check (ubuntu-x64)', rowClass, 'ubuntu-24.04', check, const <String>[],
        <String, String>{if (keep) 'unread': 'keep'}, 20, <String>[check], false);
    final List<RowJob> jobs = rowJobsOf(<RunRow>[
      row('unit', RowClass.base),
      row('guards', RowClass.base, keep: true),
      row('web', RowClass.pairwise),
      row('docs', RowClass.pairwise, keep: true),
    ]);
    RowJob job(String id) => jobs.singleWhere((RowJob j) => j.id == id);

    test('are a job of their own, which the plan table names', () {
      expect(jobs.map((RowJob j) => j.id), <String>[
        'rows-base',
        'rows-base-unread-keep',
        'rows-pairwise',
        'rows-pairwise-unread-keep',
      ]);
      expect(job('rows-base').rows.map((RunRow r) => r.check), <String>['unit']);
      expect(job('rows-base-unread-keep').rows.map((RunRow r) => r.check), <String>['guards']);
      final String table = planTableJson(jobs);
      expect(table, contains('{"id": "rows-base", "class": "base", "unread": "drop",'));
      expect(table, contains('"runners": {"ubuntu-24.04": 1}'));
      expect(table, contains('{"id": "rows-base-unread-keep", "class": "base", "unread": "keep",'));
    });

    test('of a rarer class wait for the base rows that keep them, and for no job a text-only run leaves out', () {
      expect(job('rows-pairwise').waitsFor, <String>['rows-base', 'rows-base-unread-keep']);
      expect(job('rows-pairwise-unread-keep').waitsFor, <String>['rows-base-unread-keep']);
      expect(ifOf(job('rows-pairwise-unread-keep')), isNot(contains('needs.rows-base.result')));
    });

    test('of a rarer class wait for nothing when no base row keeps them', () {
      final List<RowJob> alone = rowJobsOf(<RunRow>[
        row('unit', RowClass.base),
        row('docs', RowClass.pairwise, keep: true),
      ]);
      expect(alone.last.id, 'rows-pairwise-unread-keep');
      expect(alone.last.waitsFor, isEmpty);
    });
  });

  test('a rows job runs after a failure but not after the workflow is cancelled', () {
    const RowJob job = RowJob(
      id: 'rows-base',
      rowClass: RowClass.base,
      grant: <String, String>{},
      waitsFor: <String>[],
      oneAtATime: false,
      rows: <RunRow>[],
    );
    expect(ifOf(job),
        "\${{ !cancelled() && contains(fromJSON(needs.plan.outputs.jobs), 'rows-base') }}");
    final String text = rowJobsText(<RowJob>[job], 'steps: []\n');
    expect(text, contains('    if: \${{ !cancelled() && '));
    expect(text, isNot(contains('    if: always()')));
  });
}
