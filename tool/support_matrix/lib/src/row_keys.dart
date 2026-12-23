/// Checks the capability keys of a model against the keys the row actions know.
library;

import 'dart:io';

import 'types.dart';

/// The keys listed in the text [text]: one per line, `#` comment lines and
/// blank lines skipped.
Set<String> parseRowKeys(String text) {
  final Set<String> keys = <String>{};
  for (final String line in text.split('\n')) {
    if (line.trim().isEmpty || line.trim().startsWith('#')) {
      continue;
    }
    // A line is the key, then after a tab the key's default, which is not
    // this tool's to read. A + before the key marks it overridable by a run.
    final String key = line.split('\t').first.trim();
    keys.add(key.startsWith('+') ? key.substring(1) : key);
  }
  return keys;
}

/// The path of the row-keys file a model names as [relative], which is a path in
/// whuppi/ci's tree: the tree this tool sits in, the one the row actions read.
/// A package never holds a copy of that file, so the path is never the
/// package's own.
String treeRowKeysPath(String relative) {
  final String root =
      File.fromUri(Platform.script).parent.parent.parent.parent.path;
  return '$root/$relative';
}

/// The keys in the file at [path], relative to the current directory.
///
/// Throws a [FormatException] at `row_keys` when the file does not exist.
Set<String> readRowKeys(String path) {
  final File file = File(path);
  if (!file.existsSync()) {
    throw FormatException('row_keys: $path does not exist');
  }
  return parseRowKeys(file.readAsStringSync());
}

/// One `unknown-capability` problem for each capability key of [model], on a
/// check or on a factor value, that is not in [known].
List<Problem> checkRowKeys(Model model, Set<String> known) {
  final List<Problem> problems = <Problem>[];
  void inspect(String at, Map<String, String> capabilities) {
    for (final String key in capabilities.keys) {
      if (!known.contains(key)) {
        problems.add(Problem('unknown-capability',
            '$at.$key: "$key" is not a key the row actions know'));
      }
    }
  }

  for (final Check check in model.checks.values) {
    inspect('checks.${check.name}.capabilities', check.capabilities);
  }
  for (final World world in model.worlds) {
    for (final Factor factor in world.factors) {
      for (final FactorValue value in factor.values) {
        final String at =
            'worlds.${world.name}.factors.${factor.name}.values.${value.name}.capabilities';
        inspect(at, value.capabilities);
        for (final MapEntry<String, Map<String, String>> of
            in value.capabilitiesOf.entries) {
          inspect('$at.of.${of.key}', of.value);
        }
      }
    }
  }
  return problems;
}
