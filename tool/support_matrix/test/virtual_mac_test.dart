import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/generate.dart';
import 'package:support_matrix/src/jobs.dart';
import 'package:support_matrix/src/markdown.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/places.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// Labels `mac` (machine `vm`) and `bare` (none) of the claimed system, the
/// host `box`, and `old` whose machine `keyed` needs the key.
final Places places = parsePlaces(jsonEncode(<String, Object?>{
  'claimed_os': 'macos',
  'tools': <String>['xcode'],
  'login': <String, String>{'safari': '', 'screen': 'login'},
  'labels': <String, Object?>{
    for (final String mac in <String>['mac', 'bare', 'old'])
      mac: <String, Object?>{'title': mac, 'os': 'macos', 'version': '26', 'xcode': '26', 'cpu': 'arm64'},
    'box': <String, Object?>{'title': 'box', 'os': 'linux', 'cpu': 'x64'},
  },
  'machines': <String, Object?>{
    for (final (String name, String label, bool secret) in <(String, String, bool)>[
      ('vm', 'mac', false),
      ('keyed', 'old', true),
    ])
      name: <String, Object?>{
        'for': <String>[label],
        'host': 'box',
        'keys': <String, String>{'guest': name},
        'os': 'macos',
        'version': '26.1',
        'xcode': '26.5',
        'cpu': 'arm64',
        'boot_minutes': 12,
        'login_minutes': 8,
        'slowdown': 2,
        'secret': secret,
        'lacks': <String, String>{'chrome': 'no page there'},
        'not_shown': 'no speed',
      },
  },
}));

const String runners = '  mac: { title: here, at: { where: here }, slowdown: 3 }\n'
    '  bare: { title: bare, at: { where: here } }\n'
    '  old: { title: old, at: { where: here } }\n'
    '  box: { title: there, at: { where: there } }';

/// The check `t` of five minutes with [keys] more.
String check([String keys = '']) =>
    '  t: { group: pkg, title: T, world: w, kind: test, subject: product, timeout_minutes: 5${keys.isEmpty ? '' : ', $keys'} }';

Model parsed({String? checks, List<String>? rows}) => parseModel(
    smallModel(
        runners: runners,
        checks: checks ?? check(),
        rows: rows ?? <String>[smallRow('a1', 'b1', 'c1', runner: 'mac')]),
    places: places);

List<String> problems(Model model) =>
    <String>[for (final Problem p in deriveRows(model).problems) '${p.kind}: ${p.message}'];

RunRow only(Model model) {
  final Derived derived = deriveRows(model);
  expect(derived.problems, isEmpty);
  return derived.rows.single;
}

Generated generated(Model model) => generateBlocks(model, deriveRows(model).rows);

void expectRefused(String checks, String message) {
  expect(() => parsed(checks: checks),
      throwsA(isA<FormatException>().having((FormatException e) => e.message, 'message', message)));
}

void main() {
  group('a row of a label with a machine', () {
    test('takes the machine, its limit and its label', () {
      final RunRow row = only(parsed());
      expect(row.label, 'mac');
      expect(row.virtualMac!.machine, 'vm');
      expect(row.virtualMac!.timeoutMinutes, 12 + 2 * 5);
      expect(row.noVirtualMacWhy, isNull);
    });

    test('is one job, which decides the place by what the run uses', () {
      final Generated out = generated(parsed());
      const String on = "fromJSON(needs.plan.outputs.runners)['mac>vm'] == 'box'";
      final String rows = out.blocks['rows']!;
      expect(rows, contains(r"    name: ${{ matrix.name }}${{ matrix.virtual_mac && format(' [{0}]', matrix.virtual_mac) || '' }}" '\n'));
      expect(
          rows,
          contains('runner: "\${{ fromJSON(needs.plan.outputs.runners)[\'mac>vm\'] }}", '
              'virtual_mac: "\${{ $on && \'vm\' || \'\' }}", label: "mac", make: t, '
              'timeout_minutes: "\${{ $on && 22 || 5 }}", '
              'job_timeout_minutes: "\${{ $on && 26 || 9 }}", class: base'));
      expect(rows, isNot(contains('continue-on-error')));
      expect(rows, isNot(contains('actions: read')));
      expect(out.blocks['runner-labels'], "runner-labels: 'mac>vm'\n");
      expect(out.planTable, contains('"runners": {"mac": 1}'));
      expect(out.planTable, isNot(contains('needs_key')));
      expect(out.planTable, isNot(contains('pairs')));
      expect(rows, isNot(contains('virtual_macs')));
    });

    test('a login adds the machine\'s login minutes', () {
      expect(only(parsed(checks: check('keys: { screen: login }'))).virtualMac!.timeoutMinutes, 30);
      expect(only(parsed(checks: check('keys: { safari: true }'))).virtualMac!.timeoutMinutes, 30);
      expect(only(parsed(checks: check('keys: { screen: device }'))).virtualMac!.timeoutMinutes, 22);
    });

    test('its SLOWDOWN is multiplied by the machine\'s', () {
      final Model model = parsed(checks: check('inner_limit_seconds: 60'));
      final RunRow row = only(model);
      expect(row.args, <String>['SLOWDOWN=3']);
      expect(row.virtualMac!.args, <String>['SLOWDOWN=6']);
      expect(generated(model).blocks['rows'], contains(
          "args: \"\${{ fromJSON(needs.plan.outputs.runners)['mac>vm'] == 'box' && 'SLOWDOWN=6' || 'SLOWDOWN=3' }}\""));
    });
  });

  group('a row no machine takes', () {
    test('of a label with none says so, and keeps its label', () {
      final RunRow row = only(parsed(rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'bare')]));
      expect(row.virtualMac, isNull);
      expect(row.label, 'bare');
      expect(row.noVirtualMacWhy, 'no virtual Mac for bare');
    });

    test('with a key the machine lacks says which and why', () {
      final RunRow row = only(parsed(checks: check('keys: { chrome: true }')));
      expect(row.virtualMac, isNull);
      expect(row.noVirtualMacWhy, 'vm lacks chrome: no page there');
      expect(only(parsed(checks: check('keys: { chrome: false }'))).virtualMac, isNotNull);
    });

    test('of a check with no_virtual_mac says the check\'s word', () {
      final RunRow row = only(parsed(checks: check('no_virtual_mac: "not shown yet"')));
      expect(row.virtualMac, isNull);
      expect(row.noVirtualMacWhy, 'no_virtual_mac: not shown yet');
    });

    test('with no_virtual_mac of its own says the row\'s word, and its neighbour takes the machine', () {
      final Derived derived = deriveRows(parsed(rows: <String>[
        '{ cell: w/t/a1/b1/c1, runner: mac, no_virtual_mac: "not this one" }',
        smallRow('a2', 'b1', 'c1', runner: 'mac'),
      ]));
      expect(derived.problems, isEmpty);
      expect(derived.rows.first.virtualMac, isNull);
      expect(derived.rows.first.noVirtualMacWhy, 'no_virtual_mac: not this one');
      expect(derived.rows.last.virtualMac, isNotNull);
    });

    test('of another system is written as ever, byte for byte', () {
      final Generated out = generated(parsed(rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'box')]));
      expect(out.blocks['rows'], contains('    name: \${{ matrix.name }}\n'));
      expect(
          out.blocks['rows'],
          contains('- { name: "pkg: T (there)", runner: "\${{ fromJSON(needs.plan.outputs.runners)[\'box\'] }}", '
              'make: t, timeout_minutes: 5, job_timeout_minutes: 9, class: base }'));
      expect(out.blocks['runner-labels'], "runner-labels: 'box'\n");
      expect(out.notices, isEmpty);
    });

    test('the run is told how many need the hosted runner, and why', () {
      expect(generated(parsed(rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'bare')])).notices,
          <String>['1 row needs the hosted runner: no virtual Mac for bare']);
    });

    test('a bare label stays beside its pair in the runner labels', () {
      final Model model = parsed(rows: <String>[
        smallRow('a1', 'b1', 'c1', runner: 'mac'),
        smallRow('a2', 'b1', 'c1', runner: 'bare'),
      ]);
      expect(generated(model).blocks['runner-labels'], "runner-labels: 'bare mac>vm'\n");
    });
  });

  group('the words of the model', () {
    test('a check with no_virtual_mac that no row needs is stale', () {
      expect(
          problems(parsed(checks: check('no_virtual_mac: "x"'), rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'bare')])),
          <String>['stale-no-virtual-mac: checks.t.no_virtual_mac: none of its rows would run in a machine anyway']);
      expect(problems(parsed(checks: check('keys: { chrome: true }, no_virtual_mac: "x"'))),
          <String>['stale-no-virtual-mac: checks.t.no_virtual_mac: none of its rows would run in a machine anyway']);
    });

    test('a row\'s no_virtual_mac that no machine would have taken is stale', () {
      expect(problems(parsed(rows: <String>['{ cell: w/t/a1/b1/c1, runner: bare, no_virtual_mac: "x" }'])),
          <String>['stale-no-virtual-mac: rows[0].no_virtual_mac: the row would run in no machine anyway']);
      expect(() => parsed(rows: <String>['{ cell: w/t/a1/b1/c1, runner: mac, no_virtual_mac: " " }']),
          throwsA(isA<FormatException>().having((FormatException e) => e.message, 'message',
              'rows[0].no_virtual_mac: is empty; say why the row cannot run in a machine')));
    });

    test('a key that boots a machine is refused on a label with a machine', () {
      expect(problems(parsed(checks: check('keys: { guest: vm }'))),
          <String>['machine-key: row w/t/a1/b1/c1 on mac: guest boots a machine, and the run writes it on a row of a label that has one; remove it']);
    });

    test('virtual_mac_minutes replaces the computed limit, the row\'s before the check\'s', () {
      expect(only(parsed(checks: check('virtual_mac_minutes: 151'))).virtualMac!.timeoutMinutes, 151);
      expect(
          only(parsed(
              checks: check('virtual_mac_minutes: 151'),
              rows: <String>['{ cell: w/t/a1/b1/c1, runner: mac, virtual_mac_minutes: 90 }'])).virtualMac!.timeoutMinutes,
          90);
    });

    test('virtual_mac_minutes that no machine reads is stale', () {
      expect(
          problems(parsed(checks: check('virtual_mac_minutes: 9'), rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'bare')])),
          <String>['stale-virtual-mac-minutes: checks.t.virtual_mac_minutes: none of its rows runs in a machine']);
      expect(problems(parsed(rows: <String>['{ cell: w/t/a1/b1/c1, runner: bare, virtual_mac_minutes: 9 }'])),
          <String>['stale-virtual-mac-minutes: rows[0].virtual_mac_minutes: the row runs in no machine']);
    });

    test('a computed limit over the hosted runner\'s is timeout-over-ceiling', () {
      expect(
          problems(parsed(rows: <String>['{ cell: w/t/a1/b1/c1, runner: mac, timeout_minutes: 200 }'])),
          <String>['timeout-over-ceiling: row w/t/a1/b1/c1 on mac: the job takes 416 minutes in vm, over the runner\'s 360; state virtual_mac_minutes or no_virtual_mac']);
    });

    test('are refused when badly written, and the old ones are not known', () {
      expectRefused(check('no_virtual_mac: " "'), 'checks.t.no_virtual_mac: is empty; say why the check\'s rows cannot run in a machine');
      expectRefused(check('no_virtual_mac: "a\\nb"'), 'checks.t.no_virtual_mac: must be one line without a control character');
      expectRefused(check('virtual_mac_minutes: 0'), 'checks.t.virtual_mac_minutes: must be a whole number of minutes above 0');
      expectRefused(check('vm: false'), 'checks.t.vm: is not a known key');
      expectRefused(check('vm_why: "x"'), 'checks.t.vm_why: is not a known key');
      expect(
          () => parseModel(smallModel(runners: '  m1: { title: here, at: { where: here }, vm: {} }')),
          throwsA(isA<FormatException>()
              .having((FormatException e) => e.message, 'message', 'runners.m1.vm: is not a known key')));
    });
  });

  group('a row that boots a machine of its own', () {
    Model model() => parsed(checks: check('keys: { guest: keyed }'), rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'box')]);

    test('that needs the key is a job of its own, marked in the plan table', () {
      expect(only(model()).needsKey, isTrue);
      final Generated out = generated(model());
      expect(out.rowJobs.single.id, 'rows-base-needs-key');
      expect(out.planTable, contains('"same_repository": false, "needs_key": true, "one_at_a_time": false'));
    });

    test('that needs none is not marked', () {
      expect(only(parsed(checks: check('keys: { guest: vm }'), rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'box')])).needsKey, isFalse);
    });

    test('a rarer class waits for the base job of its own kind', () {
      RunRow row(String name, RowClass rowClass, bool needsKey) => RunRow(name, rowClass, 'box', 't',
          const <String>[], const <String, String>{}, 5, const <String>[], false, needsKey: needsKey);
      final List<RowJob> jobs = rowJobsOf(<RunRow>[
        row('a', RowClass.base, false),
        row('b', RowClass.base, true),
        row('c', RowClass.pairwise, true),
      ]);
      expect(jobs.map((RowJob j) => '${j.id} ${j.waitsFor.join()}'),
          <String>['rows-base ', 'rows-base-needs-key ', 'rows-pairwise-needs-key rows-base-needs-key']);
    });
  });

  group('the image key field of a row', () {
    String rows(String runner, {String keys = ''}) => generated(parsed(
            checks: check(keys), rows: <String>[smallRow('a1', 'b1', 'c1', runner: runner)]))
        .blocks['rows']!;

    test('is there on a row that boots a machine needing it', () {
      expect(rows('box', keys: 'keys: { guest: keyed }'), contains('needs_key: true, '));
    });

    test('follows the run on a row that may run in such a machine', () {
      const String on = "fromJSON(needs.plan.outputs.runners)['old>keyed'] == 'box'";
      expect(rows('old'), contains('needs_key: "\${{ $on && true || false }}", '));
    });

    test('is not written where no key is needed', () {
      expect(rows('mac'), isNot(contains('needs_key')));
      expect(rows('box', keys: 'keys: { guest: vm }'), isNot(contains('needs_key')));
    });
  });

  group('with the switch on, a row of the claimed system', () {
    Model on(String row, {String keys = ''}) => parseModel(
        '${smallModel(runners: runners, checks: check(keys), rows: <String>[row])}\nvirtual_macs: true\n',
        places: places);
    const String stated = 'no_virtual_mac: "not yet", roadmap: "The row in a virtual Mac"';

    test('that no machine runs is refused, naming why', () {
      expect(problems(on(smallRow('a1', 'b1', 'c1', runner: 'bare'))), <String>[
        'no-virtual-mac: row w/t/a1/b1/c1 on bare: virtual_macs is true and no virtual Mac runs the row (no virtual Mac for bare); give it a place a machine serves, or state no_virtual_mac with its roadmap line'
      ]);
      expect(problems(on(smallRow('a1', 'b1', 'c1', runner: 'mac'), keys: 'keys: { chrome: true }')).single,
          startsWith('no-virtual-mac: '));
      expect(problems(on('{ cell: w/t/a1/b1/c1, runner: mac, no_virtual_mac: "not yet" }')).single, startsWith('no-virtual-mac: '));
    });

    test('that states why, with a roadmap line, is let through', () {
      expect(problems(on('{ cell: w/t/a1/b1/c1, runner: mac, $stated }')), isEmpty);
      // Stated on a row the machine refuses anyway: the row's own word, and not stale.
      expect(problems(on('{ cell: w/t/a1/b1/c1, runner: mac, $stated }', keys: 'keys: { chrome: true }')), isEmpty);
      expect(problems(on(smallRow('a1', 'b1', 'c1', runner: 'mac'), keys: stated)), isEmpty);
    });

    test('a roadmap line that the roadmap no longer holds is refused', () {
      final Model model = on('{ cell: w/t/a1/b1/c1, runner: mac, $stated }');
      expect(roadmapProblems(model, '| The row in a virtual Mac |'), isEmpty);
      expect(<String>[for (final Problem p in roadmapProblems(model, 'nothing')) '${p.kind}: ${p.message}'],
          <String>['no-virtual-mac-roadmap: rows[0] names "The row in a virtual Mac", which the roadmap does not contain']);
    });

    test('of a system no machine stands for is not the wall\'s business', () {
      expect(problems(on(smallRow('a1', 'b1', 'c1', runner: 'box'))), isEmpty);
    });

    test('a roadmap line without no_virtual_mac is refused', () {
      expect(() => on('{ cell: w/t/a1/b1/c1, runner: mac, roadmap: "x" }'),
          throwsA(isA<FormatException>().having((FormatException e) => e.message, 'message',
              'rows[0].roadmap: names the roadmap line of no_virtual_mac, which the row does not state')));
    });
  });

  group('virtual_macs', () {
    Model model(String line) => parseModel(
        '${smallModel(runners: runners, checks: check(), rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'mac')])}\n$line\n',
        places: places);

    test('true is written at the top of the plan table', () {
      final Generated out = generated(model('virtual_macs: true'));
      expect((jsonDecode(out.planTable) as Map<String, Object?>)['virtual_macs'], isTrue);
    });

    test('false or absent leaves the table without it', () {
      for (final String line in <String>['virtual_macs: false', '']) {
        expect(generated(model(line)).planTable, isNot(contains('virtual_macs')), reason: line);
      }
    });

    test('makes the rows of a machine with an encrypted image need the key, and the strangers\' workflow takes them', () {
      Model keyed(String line) => parseModel(
          '${smallModel(runners: runners, checks: check(), rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'old')])}\n$line\n',
          places: places);
      final Generated on = generated(keyed('virtual_macs: true'));
      expect(on.rowJobs.single.id, 'rows-base-needs-key');
      expect(on.strangersJobs.map((RowJob j) => j.id), <String>['rows-base-needs-key']);
      expect(on.blocks['strangers-rows'], contains('    environment: strangers\n'));
      expect(on.strangersRunnerLabels, "runner-labels: 'old>keyed'\n");
      final Generated off = generated(keyed(''));
      expect(off.rowJobs.single.id, 'rows-base');
      expect(off.strangersJobs, isEmpty);
    });

    test('the tree of a stranger\'s row goes to one folder, with words and no shell', () {
      expect(model('strangers_source: { folder: ci, prepare: bash ci/x.sh ci }').strangersSource,
          (folder: 'ci', prepare: 'bash ci/x.sh ci'));
      expect(model('').strangersSource, (folder: '.', prepare: ''));
      for (final String bad in <String>[
        'strangers_source: { folder: a/b }',
        'strangers_source: { folder: .. }',
        'strangers_source: { prepare: "a && b" }',
        'strangers_source: { prepare: "a  b" }',
        'strangers_source: { words: x }',
      ]) {
        expect(() => model(bad), throwsA(isA<FormatException>()), reason: bad);
      }
    });

    test('is true or false', () {
      expect(() => model('virtual_macs: on-always'),
          throwsA(isA<FormatException>().having((FormatException e) => e.message, 'message', 'virtual_macs: must be true or false')));
    });
  });

  group('the strangers\' jobs', () {
    RunRow row(String name, Map<String, String> keys) => RunRow(name, RowClass.base, 'box', 't',
        const <String>[], keys, 5, const <String>[], false, needsKey: true);

    final RoadRule road =
        RoadRule.parse(File('data/strangers_rows.yml').readAsStringSync());

    test('leave out a row whose phone runs on the runner, and a job of such rows alone', () {
      final List<RowJob> jobs = rowJobsOf(<RunRow>[
        row('host', const <String, String>{'android-emulator': 'true'}),
        row('guest', const <String, String>{'android-emulator': 'true', 'android-accel': 'none'}),
        row('none', const <String, String>{}),
      ]);
      expect(strangersJobsOf(jobs, road).single.rows.map((RunRow r) => r.name), <String>['guest', 'none']);
      expect(planTableJson(jobs, road: road), contains('"strangers_left_out": 1, '));
      final List<RowJob> phones = rowJobsOf(<RunRow>[row('host', const <String, String>{'android-emulator': 'true'})]);
      expect(strangersJobsOf(phones, road), isEmpty);
      expect(planTableJson(phones, road: road), contains('"strangers": false, '));
    });
  });

  group('a walk', () {
    RunRow walked(String name, String? machine) => RunRow(name, RowClass.pairwise, 'mac', 't',
        const <String>[], const <String, String>{}, 5, const <String>[], true,
        virtualMac: machine == null ? null : VirtualMac(machine, 'box', 22, const <String>[]));

    String text(List<RunRow> rows) => rowJobsText(rowJobsOf(rows), '');

    test('whose every row has one machine runs them together in it', () {
      expect(text(<RunRow>[walked('a', 'vm'), walked('b', 'vm')]),
          contains("max-parallel: \${{ fromJSON(needs.plan.outputs.runners)['mac>vm'] == 'box' && 8 || 1 }}"));
    });

    test('with another row keeps one at a time', () {
      expect(text(<RunRow>[walked('a', 'vm'), walked('b', null)]), contains('max-parallel: 1\n'));
      expect(text(<RunRow>[walked('a', 'vm'), walked('b', 'keyed')]), contains('max-parallel: 1\n'));
    });
  });

  group('the document', () {
    String document(Model model) =>
        renderDoc(model, null, deriveRows(model).rows, const <WorldReport>[], const <Problem>[]);

    test('says where each row of the claimed system runs, and what a machine does not show', () {
      final String doc = document(parsed(rows: <String>[
        smallRow('a1', 'b1', 'c1', runner: 'mac'),
        smallRow('a2', 'b1', 'c1', runner: 'bare'),
      ]));
      expect(doc, contains('## Where the Mac rows run\n'));
      expect(doc, contains('| pkg: T (here) | `mac` | vm, macos 26.1, xcode 26.5 |\n'));
      expect(doc, contains('| `bare` | none: no virtual Mac for bare |\n'));
      expect(doc, contains('- `vm`: no speed.\n'));
    });

    test('of a model with no such row has no such part', () {
      expect(document(parsed(rows: <String>[smallRow('a1', 'b1', 'c1', runner: 'box')])),
          isNot(contains('Where the Mac rows run')));
    });
  });
}
