/// Puts generated blocks between marker lines in a file's text.
library;

import 'dart:io';

import 'types.dart';

final RegExp _begin = RegExp(r'^(\s*)# support:begin (\S+)\s*$');

RegExp _end(String name) =>
    RegExp('^\\s*# support:end ${RegExp.escape(name)}\\s*\$');

/// Replaces the lines between each `# support:begin NAME` line and its
/// `# support:end NAME` line with the block [blocks]`[NAME]`, each line
/// prefixed with the begin line's indent.
///
/// Adds `unknown-block`, `unclosed-block` and, for a text with no marker at
/// all, `missing-block` to [problems], naming [path]. A marker with a problem
/// leaves its lines as they are.
String rewrite(
  String text,
  Map<String, String> blocks,
  List<Problem> problems,
  String path,
) {
  final List<String> lines = text.split('\n');
  final List<String> out = <String>[];
  bool any = false;
  int i = 0;
  while (i < lines.length) {
    final RegExpMatch? begin = _begin.firstMatch(lines[i]);
    if (begin == null) {
      out.add(lines[i]);
      i++;
      continue;
    }
    any = true;
    final String indent = begin.group(1)!;
    final String name = begin.group(2)!;
    int close = -1;
    final RegExp end = _end(name);
    for (int j = i + 1; j < lines.length; j++) {
      if (end.hasMatch(lines[j])) {
        close = j;
        break;
      }
    }
    if (close < 0) {
      problems.add(Problem('unclosed-block', '$path: block $name has no end line'));
      out.add(lines[i]);
      i++;
      continue;
    }
    final String? block = blocks[name];
    out.add(lines[i]);
    if (block == null) {
      problems.add(Problem('unknown-block', '$path: no block named $name'));
      out.addAll(lines.sublist(i + 1, close));
    } else {
      for (final String line in block.split('\n')) {
        if (line.isNotEmpty) {
          out.add('$indent$line');
        }
      }
    }
    out.add(lines[close]);
    i = close + 1;
  }
  if (!any) {
    problems.add(Problem('missing-block', '$path: has no support:begin line'));
  }
  return out.join('\n');
}

/// The text between each marker pair of [text], by block name.
Map<String, String> blocksIn(String text) {
  final List<String> lines = text.split('\n');
  final Map<String, String> found = <String, String>{};
  for (int i = 0; i < lines.length; i++) {
    final RegExpMatch? begin = _begin.firstMatch(lines[i]);
    if (begin == null) {
      continue;
    }
    final String name = begin.group(2)!;
    final RegExp end = _end(name);
    for (int j = i + 1; j < lines.length; j++) {
      if (end.hasMatch(lines[j])) {
        found.putIfAbsent(name, () => lines.sublist(i + 1, j).join('\n'));
        break;
      }
    }
  }
  return found;
}

/// The text of [path], or null and a `missing-block` problem when there is no
/// such file.
String? readGenerated(String path, List<Problem> problems) {
  final File file = File(path);
  if (!file.existsSync()) {
    problems.add(Problem('missing-block', '$path: the file does not exist'));
    return null;
  }
  return file.readAsStringSync();
}
