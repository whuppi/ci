import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/files.dart';
import 'package:support_matrix/src/types.dart';

const Map<String, String> blocks = <String, String>{
  'one': 'first\nsecond\n',
  'two': 'only\n',
};

List<String> kinds(List<Problem> problems) =>
    problems.map((Problem p) => p.kind).toList();

void main() {
  group('rewrite', () {
    test('replaces the lines between the markers and keeps the indent', () {
      final List<Problem> problems = <Problem>[];
      final String out = rewrite(
        'a:\n    # support:begin one\n    old\n    # support:end one\nb:\n',
        blocks,
        problems,
        'f.yml',
      );
      expect(out, 'a:\n    # support:begin one\n    first\n    second\n'
          '    # support:end one\nb:\n');
      expect(problems, isEmpty);
    });

    test('fills several blocks and an empty pair', () {
      final List<Problem> problems = <Problem>[];
      final String out = rewrite(
        '# support:begin one\n# support:end one\n# support:begin two\nx\n# support:end two\n',
        blocks,
        problems,
        'f',
      );
      expect(out, '# support:begin one\nfirst\nsecond\n# support:end one\n'
          '# support:begin two\nonly\n# support:end two\n');
      expect(problems, isEmpty);
    });

    test('keeps an empty line inside a block, with no indent', () {
      final List<Problem> problems = <Problem>[];
      final String out = rewrite('  # support:begin t\n  # support:end t\n',
          <String, String>{'t': '| a |\n\nThe link.\n'}, problems, 'f');
      expect(out, '  # support:begin t\n  | a |\n\n  The link.\n  # support:end t\n');
      expect(rewrite(out, <String, String>{'t': '| a |\n\nThe link.\n'}, problems, 'f'), out);
      expect(problems, isEmpty);
    });

    test('is stable: a second rewrite changes nothing', () {
      final List<Problem> problems = <Problem>[];
      final String once =
          rewrite('  # support:begin one\n  # support:end one\n', blocks, problems, 'f');
      expect(rewrite(once, blocks, problems, 'f'), once);
    });

    test('unknown-block leaves the lines as they are', () {
      final List<Problem> problems = <Problem>[];
      const String text = '# support:begin nope\nkeep\n# support:end nope\n';
      expect(rewrite(text, blocks, problems, 'f.yml'), text);
      expect(kinds(problems), <String>['unknown-block']);
      expect(problems.single.message, allOf(contains('f.yml'), contains('nope')));
    });

    test('unclosed-block', () {
      final List<Problem> problems = <Problem>[];
      const String text = '# support:begin one\nkeep\n';
      expect(rewrite(text, blocks, problems, 'f.yml'), text);
      expect(kinds(problems), <String>['unclosed-block']);
    });

    test('an HTML comment marker is rewritten and keeps its indent', () {
      final List<Problem> problems = <Problem>[];
      final String out = rewrite(
        'text\n  <!-- support:begin one -->\n  old\n  <!-- support:end one -->\nmore\n',
        blocks,
        problems,
        'README.md',
      );
      expect(out,
          'text\n  <!-- support:begin one -->\n  first\n  second\n  <!-- support:end one -->\nmore\n');
      expect(problems, isEmpty);
    });

    test('an HTML comment marker without its end line is unclosed-block', () {
      final List<Problem> problems = <Problem>[];
      const String text = '<!-- support:begin one -->\nkeep\n';
      expect(rewrite(text, blocks, problems, 'README.md'), text);
      expect(kinds(problems), <String>['unclosed-block']);
    });

    test('an end line in the other comment style does not close a block', () {
      final List<Problem> problems = <Problem>[];
      const String text = '<!-- support:begin one -->\nkeep\n# support:end one\n';
      expect(rewrite(text, blocks, problems, 'README.md'), text);
      expect(kinds(problems), <String>['unclosed-block']);
    });

    test('blocksIn reads an HTML comment block', () {
      expect(
        blocksIn('<!-- support:begin one -->\nx\n<!-- support:end one -->\n'),
        <String, String>{'one': 'x'},
      );
    });

    test('missing-block for a text with no marker', () {
      final List<Problem> problems = <Problem>[];
      expect(rewrite('plain\n', blocks, problems, 'f.yml'), 'plain\n');
      expect(kinds(problems), <String>['missing-block']);
    });
  });

  test('blocksIn reads the text between the markers by name', () {
    expect(
      blocksIn('# support:begin one\nx\ny\n# support:end one\n'),
      <String, String>{'one': 'x\ny'},
    );
  });

  test('readGenerated reports a missing file as missing-block', () {
    final Directory dir = Directory.systemTemp.createTempSync('support_files_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final List<Problem> problems = <Problem>[];
    expect(readGenerated('${dir.path}/none.yml', problems), isNull);
    expect(kinds(problems), <String>['missing-block']);
    File('${dir.path}/here.yml').writeAsStringSync('text');
    expect(readGenerated('${dir.path}/here.yml', problems), 'text');
  });
}
