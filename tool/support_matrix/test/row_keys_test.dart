import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/row_keys.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

const String _checks =
    '  t: { group: pkg, title: T, world: w, timeout_minutes: 5, capabilities: { chrome: true } }';

const String _factors = '''
      a:
        arg: A
        values:
          a1: { capabilities: { fat: yes } }
          a2: {}''';

List<String> messages(List<Problem> problems) =>
    problems.map((Problem p) => '${p.kind}: ${p.message}').toList();

void main() {
  group('parseRowKeys', () {
    test('a default after a tab is not part of the key', () {
      expect(parseRowKeys('java\tfalse\nreport-json\ttest-results/x.json\nmake\n'),
          <String>{'java', 'report-json', 'make'});
    });

    test('the + mark before an overridable key is not part of the key', () {
      expect(parseRowKeys('+rust-cache\ttrue\n  +cache-save\nmake\n'),
          <String>{'rust-cache', 'cache-save', 'make'});
    });

    test('one key per line, comments and blank lines skipped', () {
      expect(parseRowKeys('# the keys\nchrome\n\n  firefox  \n# more\nfat\n'),
          <String>{'chrome', 'firefox', 'fat'});
    });
  });

  group('checkRowKeys', () {
    final Model model = parseModel(smallModel(checks: _checks, factors: _factors));

    test('known keys pass', () {
      expect(checkRowKeys(model, <String>{'chrome', 'fat'}), isEmpty);
    });

    test('an unknown key on a check is reported', () {
      expect(messages(checkRowKeys(model, <String>{'fat'})), <String>[
        'unknown-capability: checks.t.capabilities.chrome: "chrome" is not a key the row actions know',
      ]);
    });

    test('an unknown key on a factor value is reported', () {
      expect(messages(checkRowKeys(model, <String>{'chrome'})), <String>[
        'unknown-capability: worlds.w.factors.a.values.a1.capabilities.fat: "fat" is not a key the row actions know',
      ]);
    });

    test('each place is reported once per key', () {
      expect(checkRowKeys(model, <String>{}), hasLength(2));
    });
  });

  group('the row_keys key', () {
    test('is the path the model names, and absent when it names none', () {
      expect(parseModel('row_keys: tool/row_keys.txt\n${smallModel()}').rowKeys,
          'tool/row_keys.txt');
      expect(parseModel(smallModel()).rowKeys, isNull);
    });

    test('an empty path is refused', () {
      expect(() => parseModel('row_keys: ""\n${smallModel()}'),
          throwsA(isA<FormatException>()));
    });
  });

  group('readRowKeys', () {
    test('a path that does not exist is a FormatException at row_keys', () {
      expect(
        () => readRowKeys('no/such/row_keys.txt'),
        throwsA(isA<FormatException>().having(
            (FormatException e) => e.message, 'message', startsWith('row_keys:'))),
      );
    });
  });
}
