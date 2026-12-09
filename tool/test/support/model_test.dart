import 'package:test/test.dart';

import '../../support/src/model.dart';
import '../../support/src/types.dart';
import 'helpers.dart';

void expectPath(String yaml, String path) {
  expect(
    () => parseModel(yaml),
    throwsA(
      isA<FormatException>().having(
        (FormatException e) => e.message,
        'message',
        startsWith(path),
      ),
    ),
    reason: 'path $path',
  );
}

void main() {
  group('parseModel reads the fixture', () {
    final Model model = fixtureModel();

    test('machines, roadmap and worlds in file order', () {
      expect(model.roadmap, 'docs/CAPABILITY_ROADMAP.md');
      expect(model.machines['macos-15'], <String, String>{
        'where': 'macos',
        'system': 'macos',
        'cpu': 'arm64',
      });
      expect(model.worlds.map((World w) => w.name), <String>['web', 'native']);
    });

    test('a factor keeps its values and its binding', () {
      final World web = model.worlds.first;
      expect(web.factors.map((Factor f) => f.name),
          <String>['browser', 'where', 'version', 'variant', 'compiler', 'context']);
      expect(web.factors.first.values, <String>['chrome', 'firefox', 'safari']);
      expect((web.factors.first.from as ArgBinding).name, 'BROWSER');
      expect(web.factors[1].from, isA<MachineBinding>());
      final World native = model.worlds.last;
      expect((native.factors[2].from as RowBinding).key, 'fat-volume');
    });

    test('rules, never and independent', () {
      final World web = model.worlds.first;
      expect(web.rules, hasLength(6));
      expect(web.rules.first.proof, Proof.argued);
      expect(web.rules.first.by, <String, String>{'browser': 'safari', 'where': 'macos'});
      expect(web.rules[1].roadmap, 'The backend in a web worker');
      expect(web.never.single.at.at['where'], <String>{'linux', 'windows', 'android'});
      final World native = model.worlds.last;
      expect(native.independent.single.factors, <String>{'cpu', 'fs'});
      expect(native.rules, isEmpty);
    });
  });

  test('a scalar that is not text is read as its text', () {
    final World world = parseModel(smallModel(
      factors: '''
      a: { values: [1, 2.5, true], from: "arg A" }''',
      extra: '''
    never:
      - { at: { a: 1 }, why: one never exists }''',
    )).worlds.single;
    expect(world.factors.single.values, <String>['1', '2.5', 'true']);
    expect(world.never.single.at.at['a'], <String>{'1'});
  });

  group('parseModel refuses, naming the path', () {
    test('a missing top key', () {
      expectPath('worlds: {}', 'machines');
    });
    test('an unknown top key', () {
      expectPath('${smallModel()}zzz: 1\n', 'zzz');
    });
    test('a mistyped machines map', () {
      expectPath('machines: [a]\nworlds: {}', 'machines');
    });
    test('an unknown key in a world', () {
      expectPath(smallModel(extra: '    zzz: 1'), 'worlds.w.zzz');
    });
    test('a missing runs', () {
      expectPath(smallModel().replaceFirst('    runs: [t]\n', ''), 'worlds.w.runs');
    });
    test('an empty runs', () {
      expectPath(smallModel().replaceFirst('[t]', '[]'), 'worlds.w.runs');
    });
    test('a mistyped runs', () {
      expectPath(smallModel().replaceFirst('[t]', 'x'), 'worlds.w.runs');
    });
    test('a factor without from', () {
      expectPath(
        smallModel(factors: '      a: { values: [a1] }'),
        'worlds.w.factors.a.from',
      );
    });
    test('a from that is none of the three', () {
      expectPath(
        smallModel(factors: '      a: { values: [a1], from: sky }'),
        'worlds.w.factors.a.from',
      );
    });
    test('a factor without values', () {
      expectPath(
        smallModel(factors: '      a: { values: [], from: machine }'),
        'worlds.w.factors.a.values',
      );
    });
    test('a duplicate value', () {
      expectPath(
        smallModel(factors: '      a: { values: [x, x], from: machine }'),
        'worlds.w.factors.a.values',
      );
    });
    test('an unknown key in a factor', () {
      expectPath(
        smallModel(factors: '      a: { values: [x], from: machine, zzz: 1 }'),
        'worlds.w.factors.a.zzz',
      );
    });
    test('a never naming a missing factor', () {
      expectPath(
        smallModel(extra: '    never:\n      - { at: { zz: a1 }, why: x }'),
        'worlds.w.never[0].at.zz',
      );
    });
    test('a never naming a missing value', () {
      expectPath(
        smallModel(extra: '    never:\n      - { at: { a: a9 }, why: x }'),
        'worlds.w.never[0].at.a',
      );
    });
    test('a never with an empty why', () {
      expectPath(
        smallModel(extra: '    never:\n      - { at: { a: a1 }, why: "" }'),
        'worlds.w.never[0].why',
      );
    });
    test('a rule with a by naming a missing value', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, proof: argued, why: x, by: { b: b9 } }'''),
        'worlds.w.verdicts[0].by.b',
      );
    });
    test('a rule with a by naming a missing factor', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, proof: argued, why: x, by: { zz: b1 } }'''),
        'worlds.w.verdicts[0].by.zz',
      );
    });
    test('a rule proven by run', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, proof: run, why: x }'''),
        'worlds.w.verdicts[0].proof',
      );
    });
    test('a rule proven by covered', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, proof: covered, why: x }'''),
        'worlds.w.verdicts[0].proof',
      );
    });
    test('a rule whose proof is no proof', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, proof: maybe, why: x }'''),
        'worlds.w.verdicts[0].proof',
      );
    });
    test('a rule with an empty why', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, proof: argued, why: " " }'''),
        'worlds.w.verdicts[0].why',
      );
    });
    test('a todo rule without a roadmap', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { at: { a: a1 }, proof: todo, why: x }'''),
        'worlds.w.verdicts[0].roadmap',
      );
    });
    test('a rule without at', () {
      expectPath(
        smallModel(extra: '''
    verdicts:
      - { proof: argued, why: x }'''),
        'worlds.w.verdicts[0].at',
      );
    });
    test('an independent of three factors', () {
      expectPath(
        smallModel(extra: '''
    independent:
      - { factors: [a, b, c], why: x }'''),
        'worlds.w.independent[0].factors',
      );
    });
    test('an independent of one factor twice', () {
      expectPath(
        smallModel(extra: '''
    independent:
      - { factors: [a, a], why: x }'''),
        'worlds.w.independent[0].factors',
      );
    });
    test('an independent naming a missing factor', () {
      expectPath(
        smallModel(extra: '''
    independent:
      - { factors: [a, zz], why: x }'''),
        'worlds.w.independent[0].factors[1]',
      );
    });
    test('a group naming a missing factor', () {
      expectPath(
        smallModel(extra: '''
    groups:
      - [a, zz]'''),
        'worlds.w.groups[0][1]',
      );
    });
  });
}
