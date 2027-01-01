/// What each check proves, held to what the repository can show: a kind and a
/// subject, a writer the Makefile has, data files that are tracked and that no
/// row deletes, and, for a proof of an artifact, the release workflows that run
/// its make target.
library;

import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import 'types.dart';
import 'unread.dart';

/// The folder the release workflows are searched in.
const String _workflows = '.github/workflows';

/// A workflow file name that releases: `release.yml`, `release-assets.yaml`,
/// `self-release.yml`.
final RegExp _releaseName = RegExp(r'^(?:[^/]*-)?release(?:-[^/]*)?\.ya?ml$');

/// A call of a reusable workflow of whuppi/ci, at any ref.
final RegExp _sharedWorkflow =
    RegExp(r'^whuppi/ci/\.github/workflows/([^/@]+)@');

/// An expression of GitHub's, left in a text after the matrix was filled in.
final RegExp _expression = RegExp(r'\$\{\{.*?\}\}');

/// Whether [path] is a workflow that releases, by its file name.
bool isReleaseWorkflow(String path) =>
    _releaseName.hasMatch(path.split('/').last);

/// The release workflows of the folder the tool runs in, and for each make
/// target the files that run it.
class Releases {
  /// Creates the result of a search.
  const Releases(this.files, this.runs);

  /// The workflow files found, sorted.
  final List<String> files;

  /// Make target to the sorted files that run it.
  final Map<String, List<String>> runs;
}

/// Reads the release workflows under `.github/workflows`. A step runs a make
/// target through a `make` word of its `run:`, the `make` of its `with:` or the
/// `make` of the row it hands to an action; a job's matrix fills the
/// `matrix.<key>` expressions of each. A target that stays an expression is not
/// found, so a proof of it is listed as not run. A job that calls a workflow of
/// whuppi/ci is followed into that file in [toolTree], the tree this tool runs from: it is
/// the release the package's workflows pin, all at one ref.
Releases readReleases([String? toolTree]) {
  final String tree =
      toolTree ?? File.fromUri(Platform.script).parent.parent.parent.parent.path;
  final Directory dir = Directory(_workflows);
  if (!dir.existsSync()) {
    return const Releases(<String>[], <String, List<String>>{});
  }
  final List<String> files = <String>[
    for (final FileSystemEntity entity in dir.listSync())
      if (entity is File &&
          _releaseName.hasMatch(entity.uri.pathSegments.last))
        entity.uri.pathSegments.last,
  ]..sort();
  final Map<String, Set<String>> runs = <String, Set<String>>{};
  for (final String file in files) {
    final Object? root;
    try {
      root = loadYaml(File('$_workflows/$file').readAsStringSync());
    } on YamlException catch (error) {
      throw FormatException('$_workflows/$file: ${error.message}');
    }
    final Object? jobs = root is Map ? root['jobs'] : null;
    if (jobs is! Map) {
      continue;
    }
    _addRuns(jobs, '$_workflows/$file', runs, <String>{'$_workflows/$file'}, tree);
  }
  return Releases(files, <String, List<String>>{
    for (final MapEntry<String, Set<String>> entry in runs.entries)
      entry.key: entry.value.toList()..sort(),
  });
}

/// Adds to [runs] the targets the jobs of one workflow run, and those of the
/// workflows of this repository and of whuppi/ci ([tree]) they call. [seen] stops a call
/// loop. A job that
/// is switched off, or whose failure is allowed, runs nothing that counts.
void _addRuns(Map<Object?, Object?> jobs, String path,
    Map<String, Set<String>> runs, Set<String> seen, String tree) {
  for (final Object? job in jobs.values) {
    if (job is! Map || _off(job)) {
      continue;
    }
    final Object? called = job['uses'];
    final RegExpMatch? shared = _sharedWorkflow.firstMatch('$called');
    if (shared != null || '$called'.startsWith('./$_workflows/')) {
      final String name = shared?.group(1) ?? '$called'.split('/').last;
      final File file = File('${shared == null ? '' : '$tree/'}$_workflows/$name');
      if (seen.add(file.path) && file.existsSync()) {
        final Object? root = loadYaml(file.readAsStringSync());
        final Object? inner = root is Map ? root['jobs'] : null;
        if (inner is Map) {
          _addRuns(inner, path, runs, seen, tree);
        }
      }
      continue;
    }
    for (final Map<String, String> matrix in _combinations(job)) {
      for (final String target in _targetsOf(job, matrix)) {
        runs.putIfAbsent(target, () => <String>{}).add(path);
      }
    }
  }
}

/// Whether a job or step runs for nothing: switched off by a literal
/// `if: false`, or allowed to fail.
bool _off(Map<Object?, Object?> node) {
  final Object? condition = node['if'];
  if (condition != null &&
      RegExp(r'^\s*(\$\{\{\s*)?false(\s*\}\})?\s*$').hasMatch('$condition')) {
    return true;
  }
  return '${node['continue-on-error']}' == 'true';
}

/// The values each run of [job]'s matrix gives, one map per combination; one
/// empty map for a job with no matrix or one built at run time.
List<Map<String, String>> _combinations(Map<Object?, Object?> job) {
  final Object? strategy = job['strategy'];
  final Object? matrix = strategy is Map ? strategy['matrix'] : null;
  if (matrix is! Map) {
    return <Map<String, String>>[<String, String>{}];
  }
  List<Map<String, String>> found = <Map<String, String>>[<String, String>{}];
  bool hasAxis = false;
  for (final MapEntry<Object?, Object?> entry in matrix.entries) {
    final Object? values = entry.value;
    if (entry.key == 'include' || entry.key == 'exclude' || values is! List) {
      continue;
    }
    hasAxis = true;
    found = <Map<String, String>>[
      for (final Map<String, String> combination in found)
        for (final Object? value in values)
          <String, String>{...combination, '${entry.key}': '$value'},
    ];
  }
  final Object? include = matrix['include'];
  if (include is List) {
    final List<Map<String, String>> added = <Map<String, String>>[
      for (final Object? item in include)
        if (item is Map)
          <String, String>{
            for (final MapEntry<Object?, Object?> e in item.entries)
              '${e.key}': '${e.value}',
          },
    ];
    found = hasAxis ? <Map<String, String>>[...found, ...added] : added;
  }
  final Object? exclude = matrix['exclude'];
  if (exclude is List) {
    found = <Map<String, String>>[
      for (final Map<String, String> combination in found)
        if (!exclude.any((Object? item) =>
            item is Map &&
            item.entries.every((MapEntry<Object?, Object?> e) =>
                combination['${e.key}'] == '${e.value}')))
          combination,
    ];
  }
  return found;
}

String _filled(String text, Map<String, String> matrix) {
  String out = text;
  for (final MapEntry<String, String> entry in matrix.entries) {
    out = out.replaceAll(
        RegExp(r'\$\{\{\s*matrix\.' + RegExp.escape(entry.key) + r'\s*\}\}'),
        entry.value);
  }
  return out;
}

/// The make targets the steps of [job] run under one matrix combination.
Set<String> _targetsOf(
    Map<Object?, Object?> job, Map<String, String> matrix) {
  final Set<String> targets = <String>{};
  final Object? steps = job['steps'];
  if (steps is! List) {
    return targets;
  }
  for (final Object? step in steps) {
    if (step is! Map || _off(step)) {
      continue;
    }
    final Object? run = step['run'];
    if (run is String) {
      for (final String line in _filled(run, matrix).split('\n')) {
        targets.addAll(_commandTargets(line));
      }
    }
    final Object? inputs = step['with'];
    if (inputs is! Map) {
      continue;
    }
    final Object? make = inputs['make'];
    if (make != null) {
      targets.add(_filled('$make', matrix));
    }
    final Object? row = inputs['row'];
    if (row is Map) {
      if (row['make'] != null) {
        targets.add(_filled('${row['make']}', matrix));
      }
    } else if (row is String) {
      if (RegExp(r'^\$\{\{\s*toJSON\(matrix\)\s*\}\}$').hasMatch(row.trim())) {
        final String? named = matrix['make'];
        if (named != null) {
          targets.add(named);
        }
      } else {
        try {
          final Object? decoded = jsonDecode(_filled(row, matrix));
          if (decoded is Map && decoded['make'] != null) {
            targets.add('${decoded['make']}');
          }
        } on FormatException {
          // A row built at run time names no target that can be read.
        }
      }
    }
  }
  return targets;
}

/// The targets of each `make` command of one line of a `run:` script.
List<String> _commandTargets(String line) {
  final List<String> words = line
      .replaceFirst(RegExp(r'(^|\s)#.*$'), '')
      .replaceAll(_expression, '?')
      .split(RegExp(r'\s+'))
      .where((String w) => w.isNotEmpty)
      .toList();
  final List<String> targets = <String>[];
  for (int i = 0; i < words.length; i++) {
    if (words[i] != 'make') {
      continue;
    }
    // A dry run or a question runs nothing, and a command whose failure is
    // swallowed decides nothing.
    final List<String> rest = words.sublist(i + 1);
    if (rest.any((String w) => RegExp(
            r'^(-[a-zA-Z]*[nqt][a-zA-Z]*|--just-print|--dry-run|--recon|--question|--touch)$')
        .hasMatch(w))) {
      continue;
    }
    final int or = rest.indexOf('||');
    if (or >= 0 && or + 1 < rest.length && (rest[or + 1] == 'true' || rest[or + 1] == ':')) {
      continue;
    }
    for (int j = i + 1; j < words.length; j++) {
      final String word = words[j];
      if (word == '-C' || word == '-f') {
        j++;
      } else if (word.startsWith('-') || word.contains('=')) {
        continue;
      } else {
        final String name = word.replaceFirst(RegExp(r'[;&|)]+$'), '');
        if (name.isEmpty || RegExp(r'^[;&|<>]').hasMatch(word)) {
          break;
        }
        targets.add(name);
        if (name != word) {
          break;
        }
      }
    }
  }
  return targets;
}

/// The problems of what the checks of [model] say they prove.
List<Problem> proofProblems(Model model) {
  final List<Problem> problems = <Problem>[];
  final Map<String, String?> writers = <String, String?>{};
  Set<String> deleted = const <String>{};
  try {
    deleted = _deletedByRows(model);
  } on StateError catch (error) {
    problems.add(Problem('unread-data',
        'cannot tell which files the rows delete (unread:): ${error.message}'));
  }
  Releases? releases;
  for (final Check check in model.checks.values) {
    final bool hasRows = check.world != null;
    final bool keeps = check.keys['unread'] == 'keep';
    for (final Proof proof in check.proofs) {
      final String at = proof.name == check.name
          ? 'checks.${check.name}'
          : 'checks.${check.name}.proves.${proof.name}';
      final ProofKind? kind = proof.kind;
      final Subject? subject = proof.subject;
      if (kind == null || subject == null) {
        problems.add(Problem('no-kind',
            '$at: states no ${kind == null ? 'kind' : 'subject'}; give it kind: and subject:, or name its proofs in proves:'));
      }
      final String? writer = proof.write;
      if (writer == null) {
        if (kind == ProofKind.sync || kind == ProofKind.budget) {
          problems.add(Problem('no-writer',
              '$at: a ${kind!.name} proof names in write: the make target that writes its side'));
        }
      } else {
        final String? why =
            writers.putIfAbsent(writer, () => _makeRefusal(writer));
        if (why != null) {
          problems.add(Problem('unknown-writer',
              '$at.write: make cannot run "$writer": $why'));
        }
      }
      for (final String path in proof.data) {
        final List<String> tracked = _tracked(path);
        if (tracked.isEmpty) {
          problems.add(Problem(
              'untracked-data', '$at.data: git tracks no file at "$path"'));
        } else if (hasRows && !keeps) {
          final List<String> gone =
              tracked.where(deleted.contains).toList();
          if (gone.isNotEmpty) {
            problems.add(Problem('unread-data',
                '$at.data: every row of the check deletes "${gone.first}" (unread:); give the check keys: { unread: keep } or take the file off the list'));
          }
        }
      }
      if (subject == Subject.doc && hasRows && !keeps && model.unread != null) {
        problems.add(Problem('doc-unread',
            '$at: it proves a doc, which the rows delete (unread:); give the check keys: { unread: keep }'));
      }
      if (subject == Subject.artifact && hasRows && !keeps && model.unread != null) {
        problems.add(Problem('artifact-unread',
            '$at: it proves an artifact, which holds files the rows delete (unread:); give the check keys: { unread: keep }'));
      }
      if (subject == Subject.artifact) {
        releases ??= readReleases();
        if (releases.files.isEmpty) {
          problems.add(Problem('no-release-workflow',
              '$at: it proves an artifact and no release workflow was found in $_workflows'));
        } else if (releases.runs[check.name] == null) {
          problems.add(Problem('not-released',
              '$at: it proves an artifact and no job of ${releases.files.map((String f) => '$_workflows/$f').join(', ')} runs make ${check.name}'));
        }
      }
    }
  }
  return problems;
}

/// Why `make -n` cannot run [target], or null when it can.
String? _makeRefusal(String target) {
  final ProcessResult result =
      Process.runSync('make', <String>['-n', '--', target]);
  if (result.exitCode == 0) {
    // make answers 0 for a file or a folder of that name with no recipe.
    if (RegExp(r"Nothing to be done for|' is up to date").hasMatch('${result.stdout}')) {
      return 'it has no recipe, so it writes nothing';
    }
    return null;
  }
  final String error = '${result.stderr}'.trim();
  return error.isEmpty ? 'exit ${result.exitCode}' : error.split('\n').first;
}

/// The tracked files at [path], a file or a folder; empty when git tracks none
/// or cannot say.
List<String> _tracked(String path) {
  final ProcessResult result = Process.runSync(
      'git', <String>['--literal-pathspecs', 'ls-files', '-z', '--', path]);
  if (result.exitCode != 0) {
    return const <String>[];
  }
  return '${result.stdout}'
      .split('\u0000')
      .where((String line) => line.isNotEmpty)
      .toList();
}

/// The tracked files the model's `unread` list makes each row delete.
Set<String> _deletedByRows(Model model) {
  final List<String>? unread = model.unread;
  if (unread == null) {
    return const <String>{};
  }
  final Directory dir = Directory.systemTemp.createTempSync('proof-unread-');
  try {
    final File patterns = File('${dir.path}/patterns.txt')
      ..writeAsStringSync(<String>[for (final String p in unread) '$p\n'].join());
    return trackedMatches(patterns.path).toSet();
  } finally {
    dir.deleteSync(recursive: true);
  }
}
