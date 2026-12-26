/// Where a fence starts and ends in a document, and what it holds.
library;

import 'package:test/test.dart';

import '../lib/src/fences.dart';

MarkdownDocument read(List<String> lines) =>
    MarkdownDocument('a.md', lines.join('\n'));

/// Each fence as its first line, its last line and its body.
List<List<Object?>> places(List<String> lines) => [
  for (final fence in read(lines).fences)
    [fence.openLine, fence.closeLine, fence.body],
];

void main() {
  test('a fence of backticks and one of tildes', () {
    expect(places(['```dart', 'a', '```', '~~~dart', 'b', '~~~']), [
      [
        1,
        3,
        ['a'],
      ],
      [
        4,
        6,
        ['b'],
      ],
    ]);
  });

  test('a longer fence holds shorter ones, and tildes hold backticks', () {
    expect(places(['````md', '```dart', 'a', '```', '`````']), [
      [
        1,
        5,
        ['```dart', 'a', '```'],
      ],
    ]);
    expect(places(['~~~md', '```', '~~~']), [
      [
        1,
        3,
        ['```'],
      ],
    ]);
  });

  test('two backticks, or a backtick after the marker, are inline code', () {
    expect(places(['``dart', '```a``` b']), isEmpty);
  });

  test(
    'a closing fence holds nothing after it and is not indented by four',
    () {
      expect(places(['```', '``` a', '    ```', '   ```  ']), [
        [
          1,
          4,
          ['``` a', '    ```'],
        ],
      ]);
    },
  );

  test('a fence that nothing closes', () {
    expect(places(['```', 'a']), [
      [
        1,
        null,
        ['a'],
      ],
    ]);
  });

  test('a fence in a list item loses the indentation of its place', () {
    expect(places(['- item', '', '  ```', '  a', '', '    b', '  ```', 'c']), [
      [
        3,
        7,
        ['a', '', '  b'],
      ],
    ]);
  });

  test('a fence on the line of its list marker', () {
    expect(places(['1. ```', '   a', '   ```']), [
      [
        1,
        3,
        ['a'],
      ],
    ]);
  });

  test('a line outside the list item or the quote ends the fence', () {
    expect(places(['- ```', '  a', 'b', '```dart', 'c', '```']), [
      [
        1,
        null,
        ['a'],
      ],
      [
        4,
        6,
        ['c'],
      ],
    ]);
    expect(places(['> ```', '> a', '```dart', 'c', '```']), [
      [
        1,
        null,
        ['a'],
      ],
      [
        3,
        5,
        ['c'],
      ],
    ]);
  });

  test('a fence in a quote', () {
    expect(places(['> [!NOTE]', '> ```', '>   a', '>', '> ```']), [
      [
        2,
        5,
        ['  a', ''],
      ],
    ]);
  });

  test('a fence inside <details>', () {
    expect(places(['<details>', '', '```', 'a', '```', '', '</details>']), [
      [
        3,
        5,
        ['a'],
      ],
    ]);
  });

  test('a fence inside an HTML comment is none, and one after it is', () {
    expect(places(['<!--', '```', 'a', '```', '-->', '```', 'b', '```']), [
      [
        6,
        8,
        ['b'],
      ],
    ]);
    expect(places(['<!-- one line -->', '```', 'b', '```']), [
      [
        2,
        4,
        ['b'],
      ],
    ]);
  });

  test('a comment in a quote ends with the quote, so it hides no fence', () {
    expect(places(['> <!--', '> ```', '```', 'b', '```']), [
      [
        3,
        5,
        ['b'],
      ],
    ]);
  });

  test('a comment that starts inside a line hides no fence', () {
    expect(places(['text <!--', '```', 'b', '```', '-->']), [
      [
        2,
        4,
        ['b'],
      ],
    ]);
  });

  test('a comment inside a fence is code', () {
    expect(places(['```html', '<!--', '```', 'text']), [
      [
        1,
        3,
        ['<!--'],
      ],
    ]);
  });

  test('the language, and the source after it', () {
    Fence fence(String info) => read(['```$info', '```']).fences.single;
    expect(fence('').language, '');
    expect(fence('@example a.dart').language, '');
    expect(fence('Dart').isDart, isTrue);
    expect(fence(' dart').isDart, isTrue);
    expect(fence('dart{1,3}').isDart, isTrue);
    expect(fence('dartdoc').isDart, isFalse);
    expect(fence('dart @example a.dart#b').example, 'a.dart#b');
    expect(fence('dart  @example  a.dart').example, 'a.dart');
    expect(fence('dart @example').example, isNull);
    expect(fence('dart @example a.dart b').example, isNull);
    expect(fence('dart title @example a.dart').example, isNull);
    expect(fence('dart title @example a.dart').hasExample, isTrue);
  });

  test('the sample comments, and no other comment', () {
    final notes = read([
      '<!-- sample: shown, a, b -->',
      '  <!--samples:layout free , c-->',
      '<!-- sample: shown -->',
      '<!-- samples: other, d -->',
      '<!-- sample of jam -->',
      '```',
      '<!-- sample: shown, in a fence -->',
      '```',
    ]).notes;
    expect(
      [
        for (final note in notes)
          (note.line, note.wholeDocument, note.word, note.reason),
      ],
      [
        (1, false, 'shown', 'a, b'),
        (2, true, 'layout free', 'c'),
        (3, false, 'shown', ''),
        (4, true, null, ''),
      ],
    );
  });

  test('a fill puts the code back into its place', () {
    final document = read(['> - ```', '>   old', '>   ```', 'after  ']);
    expect(
      document.fill({
        document.fences.single: ['a', '', '  b'],
      }),
      ['> - ```', '>   a', '>', '>     b', '>   ```', 'after  '].join('\n'),
    );
  });
}
