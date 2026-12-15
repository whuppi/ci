/// The model's `unread` list as files: the file the deletion step reads, and
/// the matching of its patterns by git's own rules (`git ls-files -c -i`, the
/// command `actions/row-setup/drop_unread.sh` uses), so the meaning is the
/// deletion's.
library;

import 'dart:io';

/// The file that holds the `unread` patterns for the deletion step.
const String unreadPath = 'tool/unread.txt';

/// The text of [unreadPath]: a header line, then one pattern a line.
String unreadText(List<String> patterns) =>
    '# Written by make support-write from tool/support.yaml; do not edit.\n'
    '${<String>[for (final String pattern in patterns) '$pattern\n'].join()}';

/// The tracked files of the repository in the working directory that the
/// patterns of [patternsFile] match, by `git ls-files -c -i --exclude-from`.
/// Throws a [StateError] when git fails.
List<String> trackedMatches(String patternsFile) {
  final ProcessResult result = Process.runSync('git', <String>[
    'ls-files',
    '-c',
    '-i',
    '--exclude-from=$patternsFile',
  ]);
  if (result.exitCode != 0) {
    throw StateError('git ls-files failed (${result.exitCode}): ${result.stderr}');
  }
  return <String>[
    for (final String line in (result.stdout as String).split('\n'))
      if (line.isNotEmpty) line,
  ];
}
