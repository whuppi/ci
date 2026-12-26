/// The README's table of problems against the names the code raises, so the
/// table cannot go stale in either direction without this test failing.
library;

import 'dart:io';

import 'package:test/test.dart';

/// A problem raised with a literal name: `Problem('x', ...)`, or the name a
/// caller hands `labelProblem`.
final RegExp _literal =
    RegExp(r"(?<![A-Za-z])Problem\(\s*'([a-z0-9-]+)'|labelProblem\(\s*[^,]+,\s*'([a-z0-9-]+)'");

/// Every start of a `Problem(` call, and the text just after it.
final RegExp _call = RegExp(r'(?<![A-Za-z])Problem\(\s*([^\s,]*)');

Iterable<File> _sources() => <String>['bin', 'lib/src']
    .expand((String dir) => Directory(dir).listSync())
    .whereType<File>()
    .where((File f) => f.path.endsWith('.dart'));

void main() {
  test('the README lists the problems the code raises, and no others', () {
    final Set<String> raised = <String>{
      for (final File file in _sources())
        for (final RegExpMatch m in _literal.allMatches(file.readAsStringSync()))
          (m.group(1) ?? m.group(2))!,
    };
    final String readme = File('README.md').readAsStringSync();
    final int start = readme.indexOf('### Problems');
    final String section =
        readme.substring(start, readme.indexOf('\n## ', start));
    final Set<String> listed = <String>{
      for (final RegExpMatch m
          in RegExp(r'^\| `([a-z0-9-]+)` \|', multiLine: true).allMatches(section))
        m.group(1)!,
    };
    expect(raised.difference(listed), isEmpty,
        reason: 'raised by the code and missing from the README table');
    expect(listed.difference(raised), isEmpty,
        reason: 'in the README table and raised by nothing');
  });

  // The test above reads names that are written out; a name that reaches
  // `Problem` in a variable would slip past it.
  test('every Problem takes a written name, labelProblem apart', () {
    final List<String> other = <String>[
      for (final File file in _sources())
        for (final RegExpMatch m in _call.allMatches(file.readAsStringSync()))
          if (!m.group(1)!.startsWith("'") &&
              !(file.path.endsWith('names.dart') && m.group(1) == 'kind') &&
              !(file.path.endsWith('types.dart') && m.group(1) == 'this.kind'))
            '${file.path}: Problem(${m.group(1)}',
    ];
    expect(other, isEmpty);
  });
}
