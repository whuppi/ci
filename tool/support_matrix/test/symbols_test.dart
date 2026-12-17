import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'helpers.dart';

/// A one-symbol table `s` whose entry body is [body], already indented.
String table(String body) => 's:\n$body\n';

/// A valid entry for one system `a`.
const String valid = '''
  since: { a: "1.2" }
  source:
    a: { page: "p", quote: "q" }''';

/// Parses [text] and expects a FormatException that starts with [start].
void refuses(String text, String start) {
  expect(
    () => parseSymbols(text),
    throwsA(isA<FormatException>()
        .having((FormatException e) => e.message, 'message', startsWith(start))),
    reason: text,
  );
}

void main() {
  group('parseSymbols', () {
    test('reads a symbol with its source and an optional note', () {
      expect(
        parseSymbols(table('''
  since: { a: "1.2", b: "3" }
  source:
    a: { page: "p", quote: "q", note: "n" }
    b: { page: "p", quote: "q" }''')),
        <String, Map<String, String>>{
          's': <String, String>{'a': '1.2', 'b': '3'},
        },
      );
    });

    test("the fixture's table has 2 symbols", () {
      expect(parseSymbols(fixture('native_symbols.yaml')), hasLength(2));
    });

    test('a page on a branch is refused, a commit id or a tag is not', () {
      refuses(
        table('''
  since: { a: "1" }
  source:
    a: { page: "https://example.org/+/refs/heads/main/libc.txt", quote: "q" }'''),
        'symbols.s.source.a.page',
      );
      refuses(
        table('''
  since: { a: "1" }
  source:
    a: { page: "https://example.org/master/x.c", quote: "q" }'''),
        'symbols.s.source.a.page',
      );
      expect(parseSymbols(table('''
  since: { a: "1" }
  source:
    a: { page: "https://example.org/+/0123abcd/libc.txt", quote: "q" }''')), hasLength(1));
    });

    test('an entry without a source is refused', () {
      refuses(table('  since: { a: "1" }'), 'symbols.s.source');
    });

    test('a source for a system that is not in since is refused', () {
      refuses(
        table('''
  since: { a: "1" }
  source:
    a: { page: "p", quote: "q" }
    b: { page: "p", quote: "q" }'''),
        'symbols.s.source.b',
      );
    });

    test('a system of since without a source is refused', () {
      refuses(
        table('''
  since: { a: "1", b: "2" }
  source:
    a: { page: "p", quote: "q" }'''),
        'symbols.s.source.b',
      );
    });

    test('an empty quote is refused', () {
      refuses(
        table('''
  since: { a: "1" }
  source:
    a: { page: "p", quote: "" }'''),
        'symbols.s.source.a.quote',
      );
    });

    test('a missing page is refused', () {
      refuses(
        table('''
  since: { a: "1" }
  source:
    a: { quote: "q" }'''),
        'symbols.s.source.a.page',
      );
    });

    test('another key in a source is refused', () {
      refuses(
        table('''
  since: { a: "1" }
  source:
    a: { page: "p", quote: "q", why: "w" }'''),
        'symbols.s.source.a',
      );
    });

    test('another key in an entry is refused', () {
      refuses(table('$valid\n  extra: 1'), 'symbols.s');
    });

    test('a since value that is not a dotted number is refused', () {
      for (final String bad in <String>['"nine"', '"1."', '9', '15.0', '""']) {
        refuses(
          table('''
  since: { a: $bad }
  source:
    a: { page: "p", quote: "q" }'''),
          'symbols.s.since.a',
        );
      }
    });

    test('an entry that is not a map is refused', () {
      refuses('s: 1\n', 'symbols.s');
    });
  });
}
