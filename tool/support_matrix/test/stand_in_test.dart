import 'package:test/test.dart';

import 'package:support_matrix/src/generate.dart';
import 'package:support_matrix/src/jobs.dart';
import 'package:support_matrix/src/markdown.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// A small model whose runner `m1` has the virtual machine [vm] on `host`.
String vmModel(String vm, {List<String>? rows}) => smallModel(
      runners: '  m1: { title: here, at: { where: here }, vm: $vm }\n'
          '  host: { title: there, at: { where: there } }',
      rows: rows ?? <String>[smallRow('a1', 'b1', 'c1')],
    );

/// The rows of [yaml] with its virtual machines written in.
List<RunRow> standIns(String yaml) {
  final Model model = parseModel(yaml);
  final Derived derived = deriveRows(model);
  expect(derived.problems, isEmpty);
  return withStandIns(derived.rows, model.runners);
}

/// Expects [yaml] to be refused with the message [message] exactly.
void expectRefused(String yaml, String message) {
  expect(
    () => parseModel(yaml),
    throwsA(isA<FormatException>()
        .having((FormatException e) => e.message, 'message', message)),
  );
}

const String vmKeys = 'runner: host, minutes: 7, keys: { machine-arch: x64 }';

void main() {
  group('a runner\'s vm.use', () {
    test('is fallback when the model states none', () {
      expect(parseModel(vmModel('{ $vmKeys }')).runners['m1']!.vm!.use,
          StandInUse.fallback);
    });

    test('reads each of its three values', () {
      for (final StandInUse use in StandInUse.values) {
        expect(
            parseModel(vmModel('{ $vmKeys, use: ${use.name} }')).runners['m1']!.vm!.use,
            use);
      }
    });

    test('refuses another value, and names the three', () {
      expectRefused(vmModel('{ $vmKeys, use: never }'),
          'runners.m1.vm.use: "never" is not one of fallback, always, both');
    });

    test('refuses a key the vm does not have', () {
      expect(() => parseModel(vmModel('{ $vmKeys, using: always }')),
          throwsA(isA<FormatException>()));
    });
  });

  group('the rows of a runner with a vm', () {
    test('fallback: the row on its own runner, then the machine\'s row with the mark', () {
      final List<RunRow> rows = standIns(vmModel('{ $vmKeys }'));
      expect(rows.map((RunRow r) => r.name),
          <String>['pkg: T (here)', 'pkg: T (here) [VM]']);
      expect(rows.map((RunRow r) => r.runner), <String>['m1', 'host']);
      expect(rows[0].keys, <String, String>{'machine': 'hosted'});
      expect(rows[1].keys, <String, String>{
        'machine-arch': 'x64',
        'machine': 'vm',
        'pair': 'pkg: T (here)',
      });
      expect(rows[1].timeoutMinutes, rows[0].timeoutMinutes + 7);
      expect(rows.where(isPairBase).map((RunRow r) => r.name),
          <String>['pkg: T (here)']);
    });

    test('always: the machine\'s row alone, under the row\'s name, and no pair', () {
      final List<RunRow> rows = standIns(vmModel('{ $vmKeys, use: always }'));
      expect(rows, hasLength(1));
      expect(rows.single.name, 'pkg: T (here)');
      expect(rows.single.runner, 'host');
      expect(rows.single.keys, <String, String>{'machine-arch': 'x64'});
      expect(rows.single.timeoutMinutes, 5 + 7);
      expect(rows.where(isPairFirst), isEmpty);
      expect(rows.where(isPairBase), isEmpty);
    });

    test('both: the machine\'s row under the row\'s name, then the row on its own runner with the mark', () {
      final List<RunRow> rows = standIns(vmModel('{ $vmKeys, use: both }'));
      expect(rows.map((RunRow r) => r.name),
          <String>['pkg: T (here)', 'pkg: T (here) [hosted]']);
      expect(rows.map((RunRow r) => r.runner), <String>['host', 'm1']);
      expect(rows[0].keys,
          <String, String>{'machine-arch': 'x64', 'machine': 'vm-required'});
      expect(rows[1].keys, <String, String>{
        'machine': 'hosted',
        'pair': 'pkg: T (here)',
      });
      expect(rows[1].timeoutMinutes, 5);
      expect(rows.where(isPairBase).map((RunRow r) => r.name),
          <String>['pkg: T (here)']);
    });

    test('a runner with no vm keeps its rows as they are', () {
      final Model model = parseModel(smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')]));
      final List<RunRow> rows = deriveRows(model).rows;
      expect(withStandIns(rows, model.runners), rows);
    });
  });

  group('a check with vm: false', () {
    const String off =
        '  t: { group: pkg, title: T, world: w, kind: test, subject: product, timeout_minutes: 5, vm: false, vm_why: "the machine has no screen" }';
    String offModel(String vm, {String row = '{ cell: w/t/a1/b1/c1, runner: m1, timeout_minutes: 5 }'}) => smallModel(
          runners: '  m1: { title: here, at: { where: here }, vm: $vm }\n'
              '  host: { title: there, at: { where: there } }',
          checks: off,
          rows: <String>[row],
        );

    test('keeps its rows on their own runner alone, whatever the use', () {
      for (final StandInUse use in StandInUse.values) {
        final Model model = parseModel(offModel('{ $vmKeys, use: ${use.name} }'));
        final List<RunRow> rows = deriveRows(model).rows;
        expect(withStandIns(rows, model.runners, model.checks), rows, reason: use.name);
        final Generated generated = generateBlocks(model, rows);
        expect(generated.blocks['rows'], isNot(contains('continue-on-error')), reason: use.name);
        expect(generated.blocks['rows'], isNot(contains('machine:')), reason: use.name);
        expect(generated.planTable, contains('"runners": {"m1": 1}'), reason: use.name);
        expect(generated.planTable, contains('"pairs": []'), reason: use.name);
      }
    });

    test('keeps a walk row on its own runner too', () {
      final Model model = parseModel(offModel('{ $vmKeys }'));
      final RunRow walked = RunRow('pkg: T walk (here)', RowClass.pairwise, 'm1', 't',
          const <String>['A=a1,a2'], const <String, String>{}, 5, const <String>['w/t/a1/b1/c1'], true);
      expect(withStandIns(<RunRow>[walked], model.runners, model.checks), <RunRow>[walked]);
      expect(withStandIns(<RunRow>[walked], model.runners).single.runner, 'host');
    });

    test('under use: always is a notice, and no problem', () {
      final Model model = parseModel(offModel('{ $vmKeys, use: always }'));
      final Generated generated = generateBlocks(model, deriveRows(model).rows);
      expect(generated.problems, isEmpty);
      expect(generated.notices, <String>[
        'checks.t: vm: false keeps 1 of its rows on m1, whose vm says use: always; those rows still need that runner\'s own machines',
      ]);
    });

    test('under fallback and both is no notice', () {
      for (final String use in <String>['fallback', 'both']) {
        final Model model = parseModel(offModel('{ $vmKeys, use: $use }'));
        expect(generateBlocks(model, deriveRows(model).rows).notices, isEmpty);
      }
    });

    test('is listed with its reason, and a model with no such row lists none', () {
      final Model model = parseModel(offModel('{ $vmKeys }'));
      final List<RunRow> rows = deriveRows(model).rows;
      expect(
          keptOnOwnRunner(rows, model.runners, model.checks)
              .map(((RunRow, String) kept) => '${kept.$1.name}: ${kept.$2}'),
          <String>['pkg: T (here): the machine has no screen']);
      final String doc = renderDoc(model, null, rows, const <WorldReport>[], const <Problem>[]);
      expect(doc, contains('## Rows that never run in a virtual machine\n'));
      expect(doc, contains('| pkg: T (here) | `m1` | the machine has no screen |\n'));
      final Model plain = parseModel(vmModel('{ $vmKeys }'));
      expect(
          renderDoc(plain, null, deriveRows(plain).rows, const <WorldReport>[], const <Problem>[]),
          isNot(contains('never run in a virtual machine')));
    });

    test('on a runner with no vm changes nothing and is not listed', () {
      final Model model = parseModel(smallModel(checks: off, rows: <String>[smallRow('a1', 'b1', 'c1')]));
      final List<RunRow> rows = deriveRows(model).rows;
      expect(keptOnOwnRunner(rows, model.runners, model.checks), isEmpty);
      expect(generateBlocks(model, rows).notices, isEmpty);
    });

    test('needs its reason, and the reason needs it', () {
      String check(String keys) => smallModel(
          checks: '  t: { group: pkg, title: T, world: w, kind: test, subject: product, timeout_minutes: 5, $keys }');
      expectRefused(check('vm: false'),
          'checks.t.vm_why: a check that states vm: false says why its rows cannot run in the virtual machine');
      expectRefused(check('vm: false, vm_why: " "'),
          'checks.t.vm_why: a check that states vm: false says why its rows cannot run in the virtual machine');
      expectRefused(check('vm_why: "no screen"'),
          'checks.t.vm_why: only a check with vm: false has one');
      expectRefused(check('vm: true'),
          'checks.t.vm: only false is stated; a check runs in its runner\'s virtual machine unless it says otherwise');
      expectRefused(check('vm: no-screen, vm_why: "no screen"'), 'checks.t.vm: must be true or false');
    });
  });

  group('the jobs of a runner with a vm', () {
    String rowsText(String vm) {
      final Model model = parseModel(vmModel(vm));
      return generateBlocks(model, deriveRows(model).rows).blocks['rows']!;
    }

    String planOf(String vm) {
      final Model model = parseModel(vmModel(vm));
      return generateBlocks(model, deriveRows(model).rows).planTable;
    }

    test('fallback and both: the job on the row\'s own runner may fail, and the job reads the run', () {
      for (final String use in <String>['fallback', 'both']) {
        final String text = rowsText('{ $vmKeys, use: $use }');
        expect(text, contains("    continue-on-error: \${{ matrix.machine == 'hosted' }}\n"));
        expect(text, contains('      actions: read  # $pairPermissionsWhy\n'));
      }
    });

    test('both: the machine\'s job is never allowed to fail', () {
      final String text = rowsText('{ $vmKeys, use: both }');
      expect(text, contains('machine: "vm-required"'));
      expect(text, contains('name: "pkg: T (here) [hosted]"'));
      expect(text, isNot(contains('[VM]')));
    });

    test('always: a plain job, with no leg that may fail and no read of the run', () {
      final String text = rowsText('{ $vmKeys, use: always }');
      expect(text, isNot(contains('continue-on-error')));
      expect(text, isNot(contains('actions: read')));
      expect(text, isNot(contains('machine: "')));
      expect(text, contains("fromJSON(needs.plan.outputs.runners)['host']"));
      expect(text, isNot(contains("['m1']")));
    });

    test('the plan table names a pair by the row\'s own name, and always names none', () {
      expect(planOf('{ $vmKeys }'), contains('"pairs": ["pkg: T (here)"]'));
      expect(planOf('{ $vmKeys, use: both }'),
          contains('"pairs": ["pkg: T (here)"]'));
      expect(planOf('{ $vmKeys, use: always }'), contains('"pairs": []'));
    });

    test('the plan table counts each job on the runner that takes it', () {
      expect(planOf('{ $vmKeys }'), contains('"runners": {"host": 1, "m1": 1}'));
      expect(planOf('{ $vmKeys, use: both }'), contains('"runners": {"host": 1, "m1": 1}'));
      expect(planOf('{ $vmKeys, use: always }'), contains('"runners": {"host": 1}'));
    });

    test('always: the runner\'s own label leaves the labels the plan resolves', () {
      final Model model = parseModel(vmModel('{ $vmKeys, use: always }'));
      expect(generateBlocks(model, deriveRows(model).rows).blocks['runner-labels'],
          "runner-labels: 'host'\n");
    });
  });
}
