import 'dart:convert';

import 'package:test/test.dart';

import 'package:support_matrix/src/jobs.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/places.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';

final Places places = readPlaces('data/places.json');

const String steps = '- id: row\n  uses: ./ci/actions/row\n  with:\n    row: \${{ env.CI_ROW }}\n';

/// A model with a check that asks [check] on a drawn label, and a rarer row that
/// waits for the base rows.
Derived derived(String check) => deriveRows(parseModel('''
virtual_macs: true
generated: []
runners:
  ubuntu-24.04: { title: ubuntu-x64, at: { system: linux } }
checks:
  test: { group: pkg, title: Unit, world: native, kind: test, subject: product, timeout_minutes: 40$check }
worlds:
  native:
    view: [system]
    factors:
      check:  { from: check }
      system: { from: runner, values: [linux] }
      sdk:    { values: [pinned, floor] }
      size:   { values: [small, big] }
rows:
  - { cell: native/test/linux/pinned/small, runner: ubuntu-24.04 }
  - { cell: native/test/linux/floor/big, runner: ubuntu-24.04 }
''', places: places));

void main() {
  test('a must is a chain of six draws, each a job with no strategy and its row written out', () {
    final Derived d = derived(', hardware: { maker: intel }');
    expect(d.problems, isEmpty, reason: '${d.problems.map((Problem p) => p.message).toList()}');
    expect(d.rows.map((RunRow r) => r.draws), everyElement(6));
    final List<RowJob> jobs = rowJobsOf(d.rows);
    expect(jobs.where((RowJob j) => j.draw != null), hasLength(12));
    final String text = rowJobsText(jobs, steps);
    final String first = jobs.firstWhere((RowJob j) => j.draw?.k == 1 && j.rowClass == RowClass.base).id;
    final String chain = first.substring(0, first.length - 2);
    expect(text, contains('name: "pkg: Unit (ubuntu-x64) [draw 1 of 6]"'));
    expect(text, contains("needs.$chain-1.result == 'success' && needs.$chain-1.outputs.gave_back == 'true'"));
    expect(text, isNot(contains('strategy:')));
    // The row a draw reads is one JSON object once GitHub has filled in its
    // expressions, with the truths and numbers bare.
    final String json = text
        .split('CI_ROW: |\n')
        .last
        .split('\n')
        .first
        .trim()
        .replaceAll(RegExp(r'"\$\{\{[^}]*\}\}"'), '"x"')
        .replaceAll(RegExp(r'\$\{\{[^}]*\}\}'), '1');
    final Map<String, Object?> row = jsonDecode(json) as Map<String, Object?>;
    expect(row['draws'], 6);
    expect(row['hardware'], 'maker=intel');
    expect(row['make'], 'test');
  });

  test('a truth and a number in a drawn row keep their type, as a matrix keeps them', () {
    final String text = rowJobsText(
        rowJobsOf(derived(', hardware: { maker: intel }, keys: { fvm: false, chrome: true }').rows), steps);
    expect(text, contains('"fvm": false, "chrome": true'));
    expect(text, isNot(contains('"false"')));
  });

  test('a wish is two draws, and a row that asks nothing stays a line of its class', () {
    expect(derived(', hardware: { prefer: { maker: intel } }').rows.map((RunRow r) => r.draws), everyElement(2));
    final Derived plain = derived('');
    expect(plain.rows.map((RunRow r) => r.draws), everyElement(0));
    expect(rowJobsOf(plain.rows).map((RowJob j) => j.id), <String>['rows-base', 'rows-pairwise']);
  });

  test('a rarer class waits for the links of the base chain, and one that was skipped is no failure', () {
    final List<RowJob> jobs = rowJobsOf(derived(', hardware: { prefer: { maker: intel } }').rows);
    final RowJob rare = jobs.singleWhere((RowJob j) => j.rowClass == RowClass.pairwise && j.draw!.k == 1);
    expect(rare.waitsFor, hasLength(2));
    final String when = ifOf(rare);
    for (final String link in rare.waitsFor) {
      expect(when, contains("(needs.$link.result == 'success' || needs.$link.result == 'skipped')"));
    }
  });

  test('only a step of id row that runs actions/row is the one the gate reads', () {
    expect(rowStepRunsTheRow(steps), isTrue);
    expect(rowStepRunsTheRow('- id: row\n  uses: whuppi/ci/actions/row@v18.0.0\n'), isTrue);
    for (final String no in <String>[
      '- uses: whuppi/ci/actions/row@v18.0.0\n',
      '- id: row\n  uses: actions/checkout@v7\n- uses: whuppi/ci/actions/row@v18.0.0\n',
      '- id: row\n  uses: whuppi/ci/actions/row-run@v18.0.0\n',
      '- id: run\n  uses: ./ci/actions/row\n',
      '- id: row\n  run: make test\n',
      ': not yaml',
    ]) {
      expect(rowStepRunsTheRow(no), isFalse, reason: no);
    }
  });

  test('the strangers\' jobs stay in the plan table when the checks hold their rows only as chains', () {
    final Derived d = derived(', hardware: { maker: intel }');
    final List<RowJob> drawn = rowJobsOf(d.rows);
    final List<RowJob> undrawn = rowJobsOf(d.rows, chained: false);
    final Map<String, Object?> table = jsonDecode(planTableJson(drawn, strangers: undrawn)) as Map<String, Object?>;
    final List<Map<String, Object?>> jobs = (table['jobs']! as List<Object?>).cast<Map<String, Object?>>();
    final List<Map<String, Object?>> strangers = jobs.where((Map<String, Object?> j) => j['strangers_only'] == true).toList();
    expect(strangers.map((Map<String, Object?> j) => j['id']), <String>['rows-base', 'rows-pairwise']);
    expect(strangers.any((Map<String, Object?> j) => j.containsKey('draw')), isFalse);
  });

  test('the plan table says which draw of which chain, and counts the runner once', () {
    final Map<String, Object?> table =
        jsonDecode(planTableJson(rowJobsOf(derived(', hardware: { maker: intel }').rows))) as Map<String, Object?>;
    final List<Map<String, Object?>> jobs = (table['jobs']! as List<Object?>).cast<Map<String, Object?>>();
    Map<String, Object?> draw(Map<String, Object?> j) => j['draw']! as Map<String, Object?>;
    final Map<String, Object?> third = jobs.firstWhere((Map<String, Object?> j) => draw(j)['k'] == 3);
    expect(draw(third)['of'], 6);
    expect(third['runners'], isEmpty);
    final Map<String, Object?> one = jobs.firstWhere((Map<String, Object?> j) => draw(j)['k'] == 1);
    expect(one['runners'], <String, Object?>{'ubuntu-24.04': 1});
  });
}
