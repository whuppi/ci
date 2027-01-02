/// Puts generated blocks between marker lines in a file's text.
library;

import 'dart:io';

import 'types.dart';

final RegExp _begin =
    RegExp(r'^(\s*)(?:# support:begin (\S+)|<!-- support:begin (\S+) -->)\s*$');

/// The name a begin line marks; [begin] must be a match of [_begin].
String _nameOf(RegExpMatch begin) => (begin.group(2) ?? begin.group(3))!;

/// The end line that closes the begin line [begin] named [name], in the same
/// comment style.
RegExp _end(RegExpMatch begin, String name) {
  final String escaped = RegExp.escape(name);
  return begin.group(2) != null
      ? RegExp('^\\s*# support:end $escaped\\s*\$')
      : RegExp('^\\s*<!-- support:end $escaped -->\\s*\$');
}

/// Replaces the lines between each `# support:begin NAME` line (or
/// `<!-- support:begin NAME -->` line) and its end line with the block
/// [blocks]`[NAME]`, each line prefixed with the begin line's indent.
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
    final String name = _nameOf(begin);
    int close = -1;
    final RegExp end = _end(begin, name);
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
      // Only the piece after the block's last newline is no line of it: an empty line
      // inside a block ends a table, so it stays, without the indent.
      final List<String> body = block.split('\n');
      if (body.last.isEmpty) {
        body.removeLast();
      }
      for (final String line in body) {
        out.add(line.isEmpty ? '' : '$indent$line');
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
    final String name = _nameOf(begin);
    final RegExp end = _end(begin, name);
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

/// A job's key under `jobs:`: two spaces, the id, a colon.
final RegExp _jobKey = RegExp(r'^  ([A-Za-z0-9_-]+):\s*$');

/// The `needs:` line of a workflow's gate, the block `gate-needs`: every job id
/// of [text]'s `jobs:` map except the gate's own, sorted, with the ids of the
/// generated rows jobs [generatedIds] in place of the rows block's text. Jobs
/// inside the `rows` markers are generated and so are not read from the text.
String gateNeedsLine(String text, List<String> generatedIds) {
  final Set<String> ids = <String>{...generatedIds};
  bool inJobs = false;
  bool inRows = false;
  for (final String line in text.split('\n')) {
    if (line == 'jobs:') {
      inJobs = true;
      continue;
    }
    if (!inJobs) {
      continue;
    }
    if (line == '# support:begin rows' || line == '# support:begin strangers-rows') {
      inRows = true;
      continue;
    }
    if (line == '# support:end rows' || line == '# support:end strangers-rows') {
      inRows = false;
      continue;
    }
    final RegExpMatch? key = _jobKey.firstMatch(line);
    if (key != null && !inRows) {
      ids.add(key.group(1)!);
    }
  }
  ids.remove('gate');
  final List<String> sorted = ids.toList()..sort();
  return 'needs: [${sorted.join(', ')}]\n';
}
