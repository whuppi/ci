/// What a region shows, and what the reader of Dart text takes for a comment,
/// a string and a top-level function.
library;

import 'package:test/test.dart';

import '../lib/src/regions.dart';

DartText read(List<String> lines) => DartText(lines.join('\n'));

List<String> problems(List<String> lines) => [
  for (final problem in read(lines).regionProblems)
    '${problem.line}: ${problem.message}',
];

void main() {
  group('a region', () {
    test('loses its own indentation and keeps the rest', () {
      final file = read([
        'void f() {',
        '  // #region a',
        '  if (x) {',
        '    y();',
        '',
        '  }',
        '  // #endregion',
        '}',
      ]);
      expect(file.sample('a').lines, ['if (x) {', '  y();', '', '}']);
    });

    test('opened twice loses the indentation of each part', () {
      final file = read([
        '// #region a',
        "import 'b.dart';",
        '',
        '// #endregion',
        'void f() {',
        '  // #region a',
        '  b();',
        '  // #endregion a',
        '}',
      ]);
      expect(file.sample('a').lines, ["import 'b.dart';", '', 'b();']);
    });

    test('inside another shows no marker of either', () {
      final file = read([
        '// #region outer',
        'a();',
        '// #region inner',
        'b();',
        '// #endregion',
        'c();',
        '// #endregion',
      ]);
      expect(file.sample('outer').lines, ['a();', 'b();', 'c();']);
      expect(file.sample('inner').lines, ['b();']);
    });

    test('that overlaps another is closed by its name', () {
      final file = read([
        '// #region a',
        'a();',
        '// #region b',
        'both();',
        '// #endregion a',
        'b();',
        '// #endregion b',
      ]);
      expect(file.sample('a').lines, ['a();', 'both();']);
      expect(file.sample('b').lines, ['both();', 'b();']);
    });

    test('loses each #hide line, and a hidden line sets no indentation', () {
      final file = read([
        '// #region a',
        'hidden(); // #hide',
        '  a();',
        '  // #hide',
        "  b('// #hide');",
        '// #endregion',
      ]);
      final sample = file.sample('a');
      expect(sample.lines, ['a();', "b('// #hide');"]);
      expect(sample.hidden, [2, 4]);
    });

    test('has markers only on lines of their own, outside a string', () {
      final file = read([
        'final a = """',
        '// #region in_a_string',
        '""";',
        'b(); // #region after_code',
        '// #regional',
      ]);
      expect(file.regions, isEmpty);
      expect(file.regionProblems, isEmpty);
    });
  });

  test('a whole file is quoted without its markers and hidden lines', () {
    final file = read([
      '// #region a',
      'a();',
      '// #endregion',
      'b(); // #hide',
      '',
      'c();',
      '',
    ]);
    expect(file.sample(null).lines, ['a();', '', 'c();']);
  });

  test('a file with Windows line ends gives the same lines', () {
    final file = DartText('// #region a\r\na();\r\n// #endregion\r\n');
    expect(file.sample('a').lines, ['a();']);
  });

  test('markers that do not pair', () {
    expect(problems(['// #region']), [startsWith('1: a region with no name')]);
    expect(problems(['// #endregion']), [
      startsWith('1: an `#endregion` that closes nothing'),
    ]);
    expect(problems(['// #region a', '// #endregion b', '// #endregion']), [
      startsWith('2: an `#endregion` for `b`, which is not open'),
    ]);
    expect(problems(['', '// #region a']), [
      startsWith('2: the region `a` is never closed'),
    ]);
    expect(
      problems([
        '// #region a',
        '// #region a',
        '// #endregion',
        '// #endregion',
      ]),
      [startsWith('2: the region `a` is opened again')],
    );
  });

  test('a comment after code, and what only looks like one', () {
    final file = read([
      'a(); // yes',
      '// no',
      "a('http://b'); a(r'\\'); // yes",
      "a('\${b('//')} //');",
      "a('''",
      '// no',
      "'''); // yes",
      '/* // no /* nested */ // no',
      '*/ // no',
      "it's // a string that its line does not close",
      'a(); // yes',
    ]);
    expect(file.trailingComments, [0, 2, 6, 10]);
  });

  test('the top-level functions, and nothing else', () {
    final file = read([
      "import 'a.dart' if (dart.library.io) 'b.dart';",
      "@JS('c')",
      'external int annotated(int a);',
      'void block() {',
      '  void local() {}',
      '}',
      'Future<Map<String, (int, int)>> nested({int a = 1}) async {}',
      'T generic<T extends List<int>>(T a) => switch (a) { _ => a };',
      'Stream<int> stream(',
      '  int a,',
      ') async* {}',
      '(int, int) record() => (1, 2);',
      'void Function(int) callback(void Function() a) => (_) {};',
      'typedef Typedef = void Function(int);',
      'typedef void OldTypedef(int a);',
      'final variable = call();',
      'late final void Function(int) functionVariable;',
      'int get getter => call();',
      'class Class { Class(); void method() {} }',
      'extension type Type(int a) { void method() {} }',
      'enum Enum { a(1); const Enum(int a); }',
      "String last() => 'void inAString() {}';",
    ]);
    expect(
      [for (final f in file.topLevelFunctions) '${f.line} ${f.name}'],
      [
        '3 annotated',
        '4 block',
        '7 nested',
        '8 generic',
        '9 stream',
        '12 record',
        '13 callback',
        '22 last',
      ],
    );
  });
}
