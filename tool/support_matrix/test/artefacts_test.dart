import 'package:test/test.dart';

import 'package:support_matrix/src/artefacts.dart';
import 'package:support_matrix/src/types.dart';

const ArtefactSource source = ArtefactSource('tool/artefacts.txt', 'file', <String, String>{'a': 'arch'});

void main() {
  group('readArtefactTable', () {
    test('reads one map per line, keyed by the columns of the # columns line', () {
      final List<Map<String, String>> rows = readArtefactTable(
        '# columns: arch file\n'
        'a1\tf1.bin\n'
        'a2\tf2.bin\n',
        'tool/artefacts.txt',
      );
      expect(rows, <Map<String, String>>[
        <String, String>{'arch': 'a1', 'file': 'f1.bin'},
        <String, String>{'arch': 'a2', 'file': 'f2.bin'},
      ]);
    });

    test('a table with no # columns line is refused, naming the file', () {
      expect(
        () => readArtefactTable('a1\tf1.bin\n', 'tool/artefacts.txt'),
        throwsA(isA<FormatException>().having(
            (FormatException e) => e.message, 'message', contains('tool/artefacts.txt:1'))),
      );
    });

    test('a line of another width than the columns is refused, naming the line', () {
      expect(
        () => readArtefactTable('# columns: arch file\na1\n', 'tool/artefacts.txt'),
        throwsA(isA<FormatException>().having((FormatException e) => e.message, 'message',
            'tool/artefacts.txt:2: has 1 fields, the columns name 2')),
      );
    });
  });

  group('shippedFileOf', () {
    final List<Map<String, String>> table = <Map<String, String>>[
      <String, String>{'arch': 'a1', 'file': 'f1.bin'},
      <String, String>{'arch': 'a2', 'file': 'f2.bin'},
    ];

    test('the file of the line whose mapped column equals the cell value', () {
      expect(shippedFileOf(source, table, (String factor) => 'a2'), 'f2.bin');
    });

    test('null when no line matches the cell', () {
      expect(shippedFileOf(source, table, (String factor) => 'a9'), isNull);
    });
  });
}
