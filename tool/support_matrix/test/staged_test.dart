import 'package:test/test.dart';

import 'package:support_matrix/src/jobs.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// A small model whose last factor stages `save` then `restore` on each value
/// of `a`; [bases] is the stage factor's `bases` line.
String stagedModel({
  String stage = '      stage: { arg: STAGE, staged: true, values: [save, restore], bases: [save, restore] }',
  String cell = 'w/t/a1/*',
}) =>
    smallModel(
      factors: '      a: { arg: A, values: [a1, a2] }\n$stage',
      rows: <String>['{ cell: $cell, runner: m1, timeout_minutes: 5 }'],
    );

/// Expects [yaml] to be refused with the message [message] exactly.
void expectRefused(String yaml, String message) {
  expect(
    () => parseModel(yaml),
    throwsA(isA<FormatException>()
        .having((FormatException e) => e.message, 'message', message)),
  );
}

void main() {
  group('a staged factor', () {
    test('gives one row per value, in order, each waiting for the one before', () {
      final Derived derived = deriveRows(parseModel(stagedModel()));
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.stage), <String?>['save', 'restore']);
      expect(derived.rows.map((RunRow r) => r.stageAfter), <String?>[null, 'save']);
      expect(derived.rows.map((RunRow r) => r.args), <List<String>>[
        <String>['STAGE=save'],
        <String>['STAGE=restore'],
      ]);
      expect(derived.rows.map((RunRow r) => r.rowClass), <RowClass>[RowClass.base, RowClass.base]);
      expect(derived.rows.map((RunRow r) => r.name), <String>[
        'pkg: T save (here)',
        'pkg: T restore (here)',
      ]);
    });

    test('gives one rows job per stage, the later one waiting for the earlier', () {
      final List<RowJob> jobs = rowJobsOf(deriveRows(parseModel(stagedModel())).rows);
      expect(jobs.map((RowJob j) => j.id), <String>[
        'rows-base-stage-restore',
        'rows-base-stage-save',
      ]);
      final RowJob restore = jobs.firstWhere((RowJob j) => j.stage == 'restore');
      expect(restore.waitsFor, <String>['rows-base-stage-save']);
      expect(ifOf(restore), contains("needs.rows-base-stage-save.result == 'success'"));
      final RowJob save = jobs.firstWhere((RowJob j) => j.stage == 'save');
      expect(save.waitsFor, isEmpty);
      expect(planTableJson(jobs), contains('"stage": "save", "waits_for": []'));
      expect(planTableJson(jobs),
          contains('"stage": "restore", "waits_for": ["rows-base-stage-save"]'));
    });

    test('a one-row stage pair whose save reports no key gets no stage-key', () {
      final List<RowJob> jobs = rowJobsOf(deriveRows(parseModel(stagedModel())).rows);
      final String text = rowJobsText(jobs, 'steps: []\n');
      expect(text, isNot(contains('stage-key')));
    });

    test('a one-row stage pair whose save reports a key hands it to the restore row', () {
      final Model model = parseModel(smallModel(
        factors: '      a: { arg: A, values: [a1, a2] }\n'
            '      stage: { arg: STAGE, staged: true, values: { save: { stage_key: true }, restore: {} }, bases: [save] }',
        rows: <String>['{ cell: w/t/a1/*, runner: m1, timeout_minutes: 5 }'],
      ));
      final List<RowJob> jobs = rowJobsOf(deriveRows(model).rows);
      final String text = rowJobsText(jobs, 'steps: []\n');
      expect(text, contains('    outputs:\n      stage-key: \${{ steps.row.outputs.stage-key }}\n'));
      expect(text, contains('stage-key: "\${{ needs.rows-base-stage-save.outputs.stage-key }}"'));
    });

    test('a row on the first value stays in the stage of that value alone', () {
      final Derived derived = deriveRows(parseModel(stagedModel(cell: 'w/t/a1/save')));
      expect(derived.rows.map((RunRow r) => r.stage), <String?>['save']);
      expect(derived.rows.single.args, <String>['STAGE=save']);
    });

    test('the stages of one cell group in two classes are a stage-mixed-class problem', () {
      final Derived derived = deriveRows(parseModel(stagedModel(
        stage: '      stage: { arg: STAGE, staged: true, values: [save, restore], bases: [save] }',
        cell: 'w/t/a2/*',
      )));
      expect(derived.problems.map((Problem p) => p.kind), <String>['stage-mixed-class']);
      expect(derived.problems.single.message, contains('w/t m1 a2'));
    });

    test('a staged check on two systems is two groups: base on the first, portability on the second', () {
      final Derived derived = deriveRows(parseModel(smallModel(
        factors: '      s: { from: runner, values: [linux, macos] }\n'
            '      stage: { arg: STAGE, staged: true, values: [save, restore], bases: [save] }',
        runners: '  m1: { title: here, at: { s: linux } }\n  m2: { title: there, at: { s: macos } }',
        rows: <String>[
          '{ cell: w/t/linux/*, runner: m1, timeout_minutes: 5 }',
          '{ cell: w/t/macos/*, runner: m2, timeout_minutes: 5 }',
        ],
      )));
      expect(derived.problems, isEmpty);
      expect(derived.rows.map((RunRow r) => r.rowClass), <RowClass>[
        RowClass.base,
        RowClass.base,
        RowClass.portability,
        RowClass.portability,
      ]);
    });

    test('a factor that is not last is refused', () {
      expectRefused(
        smallModel(
          factors: '      stage: { arg: STAGE, staged: true, values: [save, restore] }\n'
              '      a: { arg: A, values: [a1, a2] }',
        ),
        'worlds.w.factors.stage.staged: a staged factor must be the last, the `*` cell stages it',
      );
    });

    test('a factor with no arg is refused', () {
      expectRefused(
        smallModel(factors: '      stage: { staged: true, values: [save, restore] }'),
        'worlds.w.factors.stage.arg: is missing, a stage hands each value to the check through the factor\'s own arg',
      );
    });

    test('a factor that stages and walks is refused', () {
      expect(
        () => parseModel(smallModel(
          factors: '      stage: { arg: STAGE, staged: true, values_from: '
              '{ file: t.tsv, value: v, title: "{v}", walk_by: g, walk_title: "{g}", '
              'walk_why: "a reason", class: c } }',
        )),
        throwsA(isA<FormatException>().having(
            (FormatException e) => e.message, 'message', contains('walks or stages, not both'))),
      );
    });
  });
}
