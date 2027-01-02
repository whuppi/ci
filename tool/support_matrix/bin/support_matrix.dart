/// The support gate: checks that every cell a package's support model allows
/// is proven or argued, and writes the blocks the model generates.
///
/// The commands are `check`, `write`, `rows`, `block NAME`, `suggest WORLD`,
/// `cell ID`, `doc`, `probe` and `lock [--flutter FILE --flutter-ref TEXT] [--bcd FILE]
/// [--native FILE]` (Flutter's file only when a range has `flutter:`), each with the option `--model PATH` and the flag
/// `--no-cache`, which makes `lock` and `check` scan again instead of reading
/// the cached scan. Exits 0 when clean,
/// 1 on problems, 2 on a usage error or an unreadable model; `doc` exits 0
/// whatever the problems are and 2 on a model or lock it cannot read. `lock`
/// and `check` run `scan.dart`, which sits beside this file, on the model's
/// seam folders; its lines come out sorted.
library;

import 'dart:convert';
import 'dart:io';

import 'package:support_matrix/src/artifacts.dart';
import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/coverage.dart';
import 'package:support_matrix/src/files.dart';
import 'package:support_matrix/src/generate.dart';
import 'package:support_matrix/src/jobs.dart';
import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/markdown.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/names.dart';
import 'package:support_matrix/src/places.dart';
import 'package:support_matrix/src/probe.dart';
import 'package:support_matrix/src/proofs.dart';
import 'package:support_matrix/src/releases.dart';
import 'package:support_matrix/src/row_keys.dart';
import 'package:support_matrix/src/rows.dart';
import 'package:support_matrix/src/runner_labels.dart';
import 'package:support_matrix/src/scan_cache.dart';
import 'package:support_matrix/src/space.dart';
import 'package:support_matrix/src/system_floors.dart';
import 'package:support_matrix/src/tables.dart';
import 'package:support_matrix/src/types.dart';
import 'package:support_matrix/src/unread.dart';
import 'package:support_matrix/src/verdict.dart';

const String _usage =
    'usage: support_matrix.dart <check | write | rows | block NAME | suggest WORLD'
    ' | cell ID | doc | probe | plan | lock [--flutter FILE --flutter-ref TEXT]'
    ' [--bcd FILE] [--native FILE] [--system DIR]>'
    ' [--model PATH] [--no-cache]';

const int _maxPerKind = 20;

/// Runs the gate on the command line [args].
void main(List<String> args) {
  exitCode = _run(args);
}

int _run(List<String> args) {
  String modelPath = 'tool/support.yaml';
  String? flutterFile;
  String? flutterRef;
  String? bcdFile;
  String? nativeFile;
  String? systemPath;
  bool useCache = true;
  final List<String> positional = <String>[];
  for (int i = 0; i < args.length; i++) {
    final String arg = args[i];
    if (arg == '--no-cache') {
      useCache = false;
    } else if (arg == '--model' ||
        arg == '--flutter' ||
        arg == '--flutter-ref' ||
        arg == '--bcd' ||
        arg == '--native' ||
        arg == '--system') {
      if (i + 1 >= args.length) {
        return _usageError('$arg needs a value');
      }
      i++;
      switch (arg) {
        case '--model':
          modelPath = args[i];
        case '--flutter':
          flutterFile = args[i];
        case '--bcd':
          bcdFile = args[i];
        case '--native':
          nativeFile = args[i];
        case '--system':
          systemPath = args[i];
        default:
          flutterRef = args[i];
      }
    } else if (arg.startsWith('--')) {
      return _usageError('unknown option $arg');
    } else {
      positional.add(arg);
    }
  }
  if (positional.isEmpty) {
    return _usageError('a command is needed');
  }
  final String command = positional.first;
  final int expected = switch (command) {
    'check' || 'write' || 'rows' || 'lock' || 'doc' || 'probe' || 'plan' => 1,
    'suggest' || 'cell' || 'block' => 2,
    _ => 0,
  };
  if (expected == 0) {
    return _usageError('unknown command $command');
  }
  if (positional.length != expected) {
    return _usageError('wrong number of arguments for $command');
  }
  if (command == 'lock' && (flutterFile == null) != (flutterRef == null)) {
    return _usageError('lock needs --flutter and --flutter-ref together');
  }
  if (command != 'lock' &&
      (flutterFile != null ||
          flutterRef != null ||
          bcdFile != null ||
          nativeFile != null ||
          systemPath != null)) {
    return _usageError(
      '--flutter, --flutter-ref, --bcd, --native and --system belong to lock',
    );
  }

  final Model model;
  final Map<String, String> runnerLabels;
  try {
    final Places places = readPlaces();
    runnerLabels = places.titles;
    Model parsed = parseModel(
      File(modelPath).readAsStringSync(),
      places: places,
    );
    final String? rowKeys = parsed.rowKeys;
    if (rowKeys != null) {
      readRowKeys(treeRowKeysPath(rowKeys));
    }
    if (parsed.docLink != null) {
      docLinkLine(parsed, _pubspecText(parsed));
    }
    final Expanded expanded = expandTables(parsed);
    if (expanded.problems.isNotEmpty) {
      _printProblems(expanded.problems);
      stdout.writeln('support: FAIL (${expanded.problems.length} problems)');
      return 1;
    }
    parsed = expanded.model;
    model = parsed;
  } on FormatException catch (error) {
    stderr.writeln('support: ${error.message}');
    return 2;
  } on FileSystemException catch (error) {
    stderr.writeln('support: ${error.message}: ${error.path}');
    return 2;
  }

  try {
    switch (command) {
      case 'check':
        return _check(model, runnerLabels, useCache);
      case 'write':
        return _write(model, runnerLabels);
      case 'rows':
        return _rows(model);
      case 'block':
        return _block(model, positional[1]);
      case 'suggest':
        return _suggest(model, positional[1]);
      case 'lock':
        if (flutterFile == null &&
            model.ranges.values.any((RangeSource r) => r.flutter != null)) {
          return _usageError(
            'lock needs --flutter and --flutter-ref: a range has flutter: (lock.sh reads FLUTTER_PLATFORMS_REF)',
          );
        }
        return _lock(
          model,
          modelPath,
          flutterFile,
          flutterRef,
          bcdFile,
          nativeFile,
          systemPath,
          useCache,
        );
      case 'doc':
        return _doc(model, runnerLabels);
      case 'probe':
        return _probe(model);
      case 'plan':
        return _plan(model, runnerLabels);
      default:
        return _cell(model, positional[1]);
    }
  } on FormatException catch (error) {
    stderr.writeln('support: ${error.message}');
    return 2;
  } on FileSystemException catch (error) {
    stderr.writeln('support: ${error.message}: ${error.path}');
    return 2;
  }
}

/// The text of `pubspec.yaml` in the current folder when the model has
/// `doc_link`, which needs its version and may need its repository; null
/// when the model has none or the file does not exist.
String? _pubspecText(Model model) {
  if (model.docLink == null) {
    return null;
  }
  final File file = File('pubspec.yaml');
  return file.existsSync() ? file.readAsStringSync() : null;
}

int _usageError(String message) {
  stderr.writeln('support: $message');
  stderr.writeln(_usage);
  return 2;
}

/// The model's lock, or null with no problem when the model has neither
/// ranges, seams nor extra calls; a missing lock is a `missing-lock` problem, and one that
/// is not what the model's ranges and the lock's own cards yield is a
/// `stale-lock` problem; one that cannot be read or parsed is `bad-lock`.
(Lock?, List<Problem>) _loadLock(Model model) {
  if (model.ranges.isEmpty && model.seams == null && model.extraCalls.isEmpty) {
    return (null, const <Problem>[]);
  }
  final String? lockPath = model.lock;
  if (lockPath == null) {
    return (
      null,
      <Problem>[
        Problem(
          'missing-lock',
          'the model has ranges, seams or calls and names no lock: add a lock key to tool/support.yaml',
        ),
      ],
    );
  }
  final File file = File(lockPath);
  if (!file.existsSync()) {
    return (
      null,
      <Problem>[Problem('missing-lock', '$lockPath: the file does not exist')],
    );
  }
  try {
    final Lock lock = decodeLock(file.readAsStringSync());
    final Lock built = buildLock(model, lock.cards, lock.flutterRef);
    final List<Problem> unlisted = listedLockProblems(model, lock, lockPath);
    if (unlisted.isNotEmpty) {
      return (null, unlisted);
    }
    final Set<String> have = lock.ranges.keys.toSet();
    final Set<String> want = built.ranges.keys.toSet();
    final bool same =
        have.length == want.length &&
        have.containsAll(want) &&
        want.every(
          (String name) =>
              jsonEncode(_fromModel(lock.ranges[name]!)) ==
              jsonEncode(_fromModel(built.ranges[name]!)),
        );
    if (!same) {
      return (
        null,
        <Problem>[
          Problem(
            'stale-lock',
            '${model.lock}: the ranges differ from what the model and the lock\'s cards yield; run lock',
          ),
        ],
      );
    }
    final List<String> engines = engineIds(model);
    final Set<String> held = lock.engines?.keys.toSet() ?? <String>{};
    if (engines.isNotEmpty &&
        (lock.engines == null ||
            held.length != engines.length ||
            !held.containsAll(engines))) {
      return (
        null,
        <Problem>[
          Problem(
            'stale-lock',
            '${model.lock}: the engines differ from the browsers the ranges with engine_of name; run lock',
          ),
        ],
      );
    }
    for (final MapEntry<String, RangeSource> entry in model.ranges.entries) {
      final Map<String, String>? held = lock.ranges[entry.key]?.features;
      final List<String> needed = entry.value.needsFeatures;
      // A list removed from the model leaves its features in the lock.
      if ((held?.length ?? 0) != needed.length ||
          !(held?.keys.toSet().containsAll(needed) ?? true)) {
        return (
          null,
          <Problem>[
            Problem(
              'stale-lock',
              '${model.lock}: ranges.${entry.key} features differ from its needs_features; run lock',
            ),
          ],
        );
      }
    }
    return (lock, const <Problem>[]);
  } on FormatException catch (error) {
    return (
      null,
      <Problem>[Problem('bad-lock', '${model.lock}: ${error.message}')],
    );
  } on FileSystemException catch (error) {
    return (
      null,
      <Problem>[Problem('bad-lock', '${model.lock}: ${error.message}')],
    );
  } on LockProblem catch (error) {
    return (
      null,
      <Problem>[
        Problem('stale-lock', '${model.lock}: ${error.problem.message}'),
      ],
    );
  }
}

/// What the model and the lock's cards alone yield of a range: all but
/// `features`, which `lock` reads from the compat data file it is given. No
/// other command has that file, so no other can derive them; their keys are
/// held to `needs_features` on their own.
Map<String, Object?> _fromModel(RangeFacts facts) => facts.toJson()
  ..remove('features')
  ..remove('released');

/// What the Dart executable runs as the scanner: the kernel snapshot of
/// [scanner], compiled once and kept under `.dart_tool/support_matrix`, or [scanner]
/// itself when [useCache] is false or the compile failed, which is then said
/// on stderr.
String _scannerProgram(String scanner, {required bool useCache}) {
  if (!useCache) {
    return scanner;
  }
  final String key = snapshotKey(
    scanner,
    Platform.script.resolve('../pubspec.lock').toFilePath(),
    Platform.version,
  );
  final String snapshot = snapshotPath(toolFolder(scanner), key);
  if (File(snapshot).existsSync()) {
    return snapshot;
  }
  final String? failure = compileSnapshot(scanner, key);
  if (failure != null) {
    stderr.write(failure);
    stderr.writeln('support: the scanner did not compile; it runs from source');
    return scanner;
  }
  return snapshot;
}

/// The lines the scanner prints for the model's seam folders, sorted, or
/// null after printing why it could not scan.
///
/// Unless [useCache] is false, a scan of the same scanner, package
/// configuration and seam files is read from the cache, and a new scan is
/// written to it; a failed scan writes nothing.
List<String>? _scan(Seams seams, {required bool useCache}) {
  final List<String> folders = seams.all;
  if (folders.isEmpty) {
    return <String>[];
  }
  final String scanner = Platform.script.resolve('scan.dart').toFilePath();
  // A model that narrows a file needs every import of the package, so the package's
  // source folder is read for import edges too.
  final List<String> args = <String>[
    ...folders,
    if (seams.runsOn.isNotEmpty) ...<String>['--facts', 'lib'],
  ];
  final List<String> scannedFolders = <String>[
    ...folders,
    if (seams.runsOn.isNotEmpty) 'lib',
  ];
  for (final String folder in scannedFolders) {
    if (!Directory(folder).existsSync()) {
      stderr.writeln('support: no such folder: $folder');
      return null;
    }
  }
  final String? key = useCache
      ? scanKey(scannedFolders, '.dart_tool/package_config.json', scanner)
      : null;
  if (key != null) {
    final List<String>? hit = readScan(key);
    if (hit != null) {
      return hit;
    }
  }
  final ProcessResult result = Process.runSync(
    Platform.resolvedExecutable,
    <String>[_scannerProgram(scanner, useCache: useCache), ...args],
  );
  if (result.exitCode != 0) {
    stderr.write(result.stderr);
    stderr.writeln('support: the scanner failed (exit ${result.exitCode})');
    return null;
  }
  final List<String> lines = <String>[
    for (final String line in '${result.stdout}'.split('\n'))
      if (line.isNotEmpty) line,
  ];
  if (key != null) {
    writeScan(key, lines);
  }
  return lines;
}

bool _sameLines(List<String> a, List<String> b) {
  if (a.length != b.length) {
    return false;
  }
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

/// The `.dart` files under the model's `source` folders, in path order.
List<SourceFile> _sourceFiles(Model model) {
  final List<String> paths = <String>[];
  for (final String folder in model.source) {
    final Directory dir = Directory(folder);
    if (!dir.existsSync()) {
      throw FormatException('source: no such folder: $folder');
    }
    for (final FileSystemEntity entity in dir.listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        paths.add(entity.path);
      }
    }
  }
  paths.sort();
  return <SourceFile>[
    for (final String path in paths)
      (path: path, text: File(path).readAsStringSync()),
  ];
}

/// The names and years of the systems' releases, from the tool's own table.
SystemReleases _systemReleases() =>
    systemReleasesOfTool(File.fromUri(Platform.script).parent.parent.path);

int _lock(
  Model model,
  String modelPath,
  String? flutterFile,
  String? flutterRef,
  String? bcdFile,
  String? nativeFile,
  String? systemPath,
  bool useCache,
) {
  final File? source = flutterFile == null ? null : File(flutterFile);
  if (source != null && !source.existsSync()) {
    stderr.writeln('support: no such file: $flutterFile');
    return 2;
  }
  if (nativeFile != null && !File(nativeFile).existsSync()) {
    stderr.writeln('support: no such file: $nativeFile');
    return 2;
  }
  if (systemPath != null && !Directory(systemPath).existsSync()) {
    stderr.writeln('support: no such folder: $systemPath');
    return 2;
  }
  Lock lock;
  try {
    lock = buildLock(
      model,
      source == null
          ? <String, Map<String, String>>{}
          : parseCards(source.readAsStringSync()),
      flutterRef ?? '',
    );
  } on LockProblem catch (error) {
    _printProblems(<Problem>[error.problem]);
    return 1;
  }
  final Seams? seams = model.seams;
  if (seams != null || model.extraCalls.isNotEmpty) {
    final (int?, Lock?) withCalls = _lockCalls(
      model,
      modelPath,
      lock,
      seams,
      bcdFile,
      nativeFile,
      systemPath,
      useCache,
    );
    if (withCalls.$1 != null) {
      return withCalls.$1!;
    }
    lock = withCalls.$2!;
  }
  final List<String> engines = engineIds(model);
  if (engines.isNotEmpty) {
    final (int?, Lock?) withEngines = _lockEngines(lock, engines, bcdFile);
    if (withEngines.$1 != null) {
      return withEngines.$1!;
    }
    lock = withEngines.$2!;
  }
  if (model.ranges.values.any((RangeSource r) => r.needsFeatures.isNotEmpty)) {
    final (int?, Lock?) withFeatures = _lockFeatures(model, lock, bcdFile);
    if (withFeatures.$1 != null) {
      return withFeatures.$1!;
    }
    lock = withFeatures.$2!;
  }
  if (bcdFile != null) {
    try {
      lock = withReleaseDates(
        model,
        lock,
        jsonDecode(File(bcdFile).readAsStringSync()),
      );
    } on FormatException catch (error) {
      stderr.writeln('support: ${error.message}');
      return 2;
    }
  }
  if (model.claims.isNotEmpty) {
    final List<Problem> releases = <Problem>[
      if (source != null)
        ...archEndProblems(model, _systemReleases(), source.readAsStringSync()),
    ];
    supportedLines(model, lock, _systemReleases(), releases);
    if (releases.isNotEmpty) {
      _printProblems(releases);
      return 1;
    }
  }
  final String? lockPath = model.lock;
  if (lockPath == null) {
    _printProblems(<Problem>[
      Problem(
        'missing-lock',
        'the model names no lock: add a lock key to tool/support.yaml',
      ),
    ]);
    return 2;
  }
  final File lockFile = File(lockPath);
  lockFile.parent.createSync(recursive: true);
  lockFile.writeAsStringSync(encodeLock(lock));
  stdout.writeln(lockPath);
  return 0;
}

/// [lock] with the features of each range's `needs_features` read from the
/// compat data file [bcdFile], or the exit code when it stops.
(int?, Lock?) _lockFeatures(Model model, Lock lock, String? bcdFile) {
  if (bcdFile == null) {
    return (_usageError('lock needs --bcd: a range has needs_features'), null);
  }
  final File file = File(bcdFile);
  if (!file.existsSync()) {
    stderr.writeln('support: no such file: $bcdFile');
    return (2, null);
  }
  final Object? bcd;
  try {
    bcd = jsonDecode(file.readAsStringSync());
  } on FormatException catch (error) {
    stderr.writeln('support: ${error.message}');
    return (2, null);
  }
  final List<Problem> problems = <Problem>[];
  final Map<String, RangeFacts> ranges = <String, RangeFacts>{...lock.ranges};
  for (final MapEntry<String, RangeSource> entry in model.ranges.entries) {
    if (entry.value.needsFeatures.isEmpty) {
      continue;
    }
    final RangeFacts facts =
        ranges[entry.key] ?? RangeFacts(phrase: '', arch: '');
    ranges[entry.key] = facts.withFeatures(
      featureVersions(entry.value, entry.key, bcd, problems),
    );
  }
  if (problems.isNotEmpty) {
    _printProblems(problems);
    return (1, null);
  }
  return (
    null,
    Lock(
      lock.flutterRef,
      lock.cards,
      ranges,
      sources: lock.sources,
      calls: lock.calls,
      engines: lock.engines,
    ),
  );
}

/// [lock] with the engines of the releases of the browsers [ids] read from the
/// compat data file [bcdFile], or the exit code when it stops.
(int?, Lock?) _lockEngines(Lock lock, List<String> ids, String? bcdFile) {
  if (bcdFile == null) {
    return (_usageError('lock needs --bcd: a range has engine_of'), null);
  }
  final File file = File(bcdFile);
  if (!file.existsSync()) {
    stderr.writeln('support: no such file: $bcdFile');
    return (2, null);
  }
  try {
    final Map<String, Map<String, EngineRelease>> engines = engineReleases(
      jsonDecode(file.readAsStringSync()),
      ids,
    );
    return (
      null,
      Lock(
        lock.flutterRef,
        lock.cards,
        lock.ranges,
        sources: lock.sources,
        calls: lock.calls,
        engines: engines,
      ),
    );
  } on FormatException catch (error) {
    stderr.writeln('support: ${error.message}');
    return (2, null);
  }
}

/// [lock] with the model's scanned calls resolved, or the exit code when it
/// stops.
(int?, Lock?) _lockCalls(
  Model model,
  String modelPath,
  Lock lock,
  Seams? seams,
  String? bcdFile,
  String? nativeFile,
  String? systemPath,
  bool useCache,
) {
  if (bcdFile == null && trackedIds(model, bcdKind).isNotEmpty) {
    return (_usageError('lock needs --bcd: a range tracks bcd/...'), null);
  }
  final List<String>? scanned = seams == null
      ? <String>[]
      : _scan(seams, useCache: useCache);
  if (scanned == null) {
    return (2, null);
  }
  final List<String> lines = expectedLines(model, scanned);
  Object? bcd = const <String, Object?>{};
  final Map<String, String> sources = <String, String>{};
  Map<String, Map<String, String>> symbols = <String, Map<String, String>>{};
  final File table = File(
    nativeFile ?? '${File(modelPath).parent.path}/native_symbols.yaml',
  );
  try {
    if (bcdFile != null) {
      final File file = File(bcdFile);
      if (!file.existsSync()) {
        stderr.writeln('support: no such file: $bcdFile');
        return (2, null);
      }
      bcd = jsonDecode(file.readAsStringSync());
      final String? version = bcdVersion(bcd);
      if (version == null) {
        stderr.writeln('support: $bcdFile has no __meta.version');
        return (2, null);
      }
      sources['bcd'] = version;
    }
    final List<ComputedSystem> computed = computedSystemsOfTool(
      File.fromUri(Platform.script).parent.parent.path,
    );
    if (table.existsSync()) {
      symbols = parseSymbols(
        table.readAsStringSync(),
        computed: <String>{
          for (final ComputedSystem system in computed) system.id,
        },
      );
    }
    symbols = withComputedFloors(
      symbols,
      lines
          .where((String l) => l.startsWith('native '))
          .map((String l) => l.split(' ').skip(2).join(' ')),
      trackedIds(model, nativeKind).toSet(),
      systemPath == null ? null : Directory(systemPath),
      computed,
    );
  } on FormatException catch (error) {
    stderr.writeln('support: ${error.message}');
    return (2, null);
  }
  final List<String> tracked = trackedIds(model, nativeKind);
  final Resolved resolved = resolveCalls(
    lines,
    model,
    bcd,
    symbols,
    tablePath: table.path,
    onBySymbol: (model.seams?.runsOn ?? const <RunsOn>[]).isEmpty
        ? null
        : onBySymbol(model, scanned, tracked),
    computed: <String>{
      for (final ComputedSystem system in computedSystemsOfTool(
        File.fromUri(Platform.script).parent.parent.path,
      ))
        system.id,
    },
  );
  final List<Problem> problems = <Problem>[
    ...resolved.problems,
    ...staleSymbols(lines, symbols),
    ...runsOnProblems(model, scannedFiles(scanned), tracked),
    ...narrowedProblems(model, scanned, tracked),
  ];
  if (problems.isNotEmpty) {
    _printProblems(problems);
    return (1, null);
  }
  return (
    null,
    Lock(
      lock.flutterRef,
      lock.cards,
      lock.ranges,
      sources: sources,
      calls: resolved.calls,
    ),
  );
}

/// What the gate finds in a model: the derived rows, the generated blocks and
/// the judged worlds, with every problem they raise.
class _Analysis {
  /// Creates an analysis.
  const _Analysis(this.derived, this.generated, this.reports, this.problems);

  /// The rows the model asks for, derived.
  final Derived derived;

  /// The generated blocks.
  final Generated generated;

  /// One report per world of the model, in order.
  final List<WorldReport> reports;

  /// The problems of deriving, generating and judging; never a stale or
  /// missing file.
  final List<Problem> problems;
}

/// The text of the model's `row_steps` file, the steps every rows job runs; a
/// model with no `row_steps` key has none. A file that is missing, or that
/// reads the matrix, is a `row-steps` problem.
String _rowStepsText(Model model, List<Problem> problems) {
  final String? path = model.rowSteps;
  if (path == null) {
    return '';
  }
  final File file = File(path);
  if (!file.existsSync()) {
    problems.add(Problem('row-steps', '$path: the file does not exist'));
    return '';
  }
  final String text = file.readAsStringSync();
  if (_readsMatrix(text)) {
    problems.add(Problem('row-steps',
        '$path: the steps read the row from env.$rowVariable, not from matrix (toJSON(matrix) is env.$rowVariable, matrix.make is fromJSON(env.$rowVariable).make)'));
  }
  return text;
}

/// Whether an expression of [steps] reads the `matrix` context: one between
/// `\${{` and `}}`, or the value of an `if:`, which needs neither. A comment is
/// not read.
bool _readsMatrix(String steps) {
  final RegExp read = RegExp(r'(?<![\w.-])matrix\s*[.\[)]');
  final List<String> lines = <String>[
    for (final String line in steps.split('\n'))
      if (!line.trimLeft().startsWith('#')) line,
  ];
  if (RegExp(r'\$\{\{.*?\}\}', dotAll: true)
      .allMatches(lines.join('\n'))
      .any((Match m) => read.hasMatch(m[0]!))) {
    return true;
  }
  final RegExp condition = RegExp(r'^(\s*(?:- )?)if:(.*)$');
  int? under;
  for (final String line in lines) {
    final Match? start = condition.firstMatch(line);
    if (start != null) {
      under = start[1]!.length;
      if (read.hasMatch(start[2]!)) {
        return true;
      }
    } else if (under != null && line.length - line.trimLeft().length > under) {
      if (read.hasMatch(line)) {
        return true;
      }
    } else if (line.trim().isNotEmpty) {
      under = null;
    }
  }
  return false;
}

/// Derives the rows, generates the blocks and judges every world of [model].
/// [runnerLabels] is the standard-title table read with the model.
_Analysis _analyse(Model model, Lock? lock, Map<String, String> runnerLabels) {
  String? roadmapText;
  final String? roadmapPath = model.roadmap;
  if (roadmapPath != null && File(roadmapPath).existsSync()) {
    roadmapText = File(roadmapPath).readAsStringSync();
  }
  final Derived derived = deriveRows(model, lock);
  final List<Problem> stepProblems = <Problem>[
    ...roadmapProblems(model, roadmapText),
  ];
  // A drawn row's job reads what its draw said from the step that ran the row.
  final String? stepsPath = model.rowSteps;
  if (stepsPath != null &&
      derived.rows.any((RunRow r) => r.draws > 0) &&
      File(stepsPath).existsSync() &&
      !rowStepRunsTheRow(File(stepsPath).readAsStringSync())) {
    stepProblems.add(Problem('row-steps',
        '$stepsPath: a row is drawn, and no step of id row runs actions/row; write `id: row` on the step `uses: whuppi/ci/actions/row@vX.Y.Z`, whose outputs say whether a draw gave its runner back'));
  }
  final String? ref = _strangersRef(model);
  final Generated generated = generateBlocks(
    model,
    derived.rows,
    lock,
    _pubspecText(model),
    _rowStepsText(model, stepProblems),
    _systemReleases(),
    ref == null ? '' : _strangersStepText(model, ref),
  );
  final List<Problem> artifactProblems = <Problem>[];
  final List<WorldReport> reports = <WorldReport>[
    for (final World world in model.worlds)
      judge(
        world,
        derived.rows,
        roadmapText,
        compareRanges: lock == null
            ? null
            : (String range, String other) {
                final List<Problem> found = <Problem>[];
                rangeEngineProblems(model, lock, range, other, found);
                return found;
              },
        artifacts: _readArtifacts(world, artifactProblems),
        listedWords: lock == null
            ? null
            : (String card) {
                final RangeFacts? facts = lock.ranges[card];
                return facts == null ? null : cardWords(facts.arch);
              },
      ),
  ];
  final String? rowKeysPath = model.rowKeys;
  return _Analysis(derived, generated, reports, <Problem>[
    if (rowKeysPath != null)
      ...checkRowKeys(model, readRowKeys(treeRowKeysPath(rowKeysPath))),
    ...checkRunnerLabels(model, runnerLabels),
    ...proofProblems(model),
    ...checkNames(model, derived.rows),
    ...derived.problems,
    ...unrunExceptions(model, derived.rows),
    ...generated.problems,
    ...checkCalls(
      model,
      lock,
      model.seams == null ? const <SourceFile>[] : _sourceFiles(model),
      ranges: rangesToCheck(model, reports),
    ),
    for (final WorldReport report in reports) ...report.problems,
    ...artifactProblems,
    ...stepProblems,
  ]);
}

/// The rows of [world]'s artifact table, read from its file; a missing or
/// malformed file adds a `bad-table` problem to [problems] and yields null.
List<Map<String, String>>? _readArtifacts(World world, List<Problem> problems) {
  final ArtifactSource? source = world.artifacts;
  if (source == null) {
    return null;
  }
  final File file = File(source.file);
  if (!file.existsSync()) {
    problems.add(
      Problem(
        'bad-table',
        '${world.name}: the artifact table ${source.file} does not exist',
      ),
    );
    return null;
  }
  try {
    return readArtifactTable(file.readAsStringSync(), source.file);
  } on FormatException catch (error) {
    problems.add(Problem('bad-table', '${world.name}: ${error.message}'));
    return null;
  }
}

/// The text of the model's document.
String _docText(Model model, Lock? lock, _Analysis analysis) => renderDoc(
  model,
  lock,
  analysis.derived.rows,
  analysis.reports,
  analysis.problems,
  releases: readReleases(),
  systemReleases: _systemReleases(),
);

int _check(Model model, Map<String, String> runnerLabels, bool useCache) {
  final (Lock?, List<Problem>) loaded = _loadLock(model);
  if (loaded.$2.isNotEmpty) {
    _printProblems(loaded.$2);
    stdout.writeln('support: FAIL (${loaded.$2.length} problems)');
    return 1;
  }
  final Lock? lock = loaded.$1;
  final List<Problem> problems = <Problem>[];
  final Seams? seams = model.seams;
  if (seams != null || model.extraCalls.isNotEmpty) {
    final List<String>? scanned = seams == null
        ? <String>[]
        : _scan(seams, useCache: useCache);
    if (scanned == null) {
      return 2;
    }
    if (lock == null ||
        !_sameLines(expectedLines(model, scanned), callLines(lock)) ||
        !needsMatch(model, lock)) {
      problems.add(
        Problem(
          'stale-lock',
          '${model.lock}: the calls differ from what the seam folders and the needs hold; run lock',
        ),
      );
    }
    // What `lock` would refuse of the files' systems, and needs no maker's file for.
    final List<String> tracked = trackedIds(model, nativeKind);
    problems.addAll(<Problem>[
      if (lock != null) ...lockedSystemProblems(model, scanned, lock, tracked),
      ...runsOnProblems(model, scannedFiles(scanned), tracked),
      ...narrowedProblems(model, scanned, tracked),
    ]);
  }
  final _Analysis analysis = _analyse(model, lock, runnerLabels);
  final Generated generated = analysis.generated;
  for (final WorldReport report in analysis.reports) {
    stdout.writeln(_summary(report));
  }
  problems.addAll(analysis.problems);
  final Set<String> carried = <String>{};
  for (final String path in model.generated) {
    final String? text = readGenerated(path, problems);
    if (text == null) {
      continue;
    }
    carried.addAll(blocksIn(text).keys);
    // GitHub runs no workflow over 500 KB.
    if (text.length > 400 * 1024) {
      problems.add(Problem('workflow-size',
          '$path: ${(text.length / 1024).round()} KB with ${generated.rowJobs.where((RowJob j) => j.draw?.k == 1).length} drawn rows; GitHub runs no workflow over 500 KB'));
    }
    final String after = rewrite(
      text,
      _blocksFor(path, text, generated),
      problems,
      path,
    );
    if (after != text) {
      final Map<String, String> was = blocksIn(text);
      final Map<String, String> now = blocksIn(after);
      final List<String> names = <String>[
        for (final String name in now.keys)
          if (was[name] != now[name]) name,
      ];
      problems.add(Problem('stale-block', '$path: ${names.join(', ')}'));
    }
  }
  problems.addAll(_rowsOfProblems(model));
  problems.addAll(_strangersProblems(model, generated));
  if (model.generated.isNotEmpty) {
    if (generated.rowJobs.isNotEmpty && !carried.contains('rows')) {
      problems.add(
        Problem(
          'bad-rows-block',
          'the model has rows and no generated file carries the rows block; add its marker lines to the workflow',
        ),
      );
    }
    if (!carried.contains('gate-needs')) {
      problems.add(
        Problem(
          'bad-gate-block',
          'no generated file carries the gate-needs block; add its marker lines to the gate job',
        ),
      );
    }
  }
  final File planFile = File(planTablePath);
  if (!planFile.existsSync()) {
    problems.add(
      Problem('stale-plan', '$planTablePath: the file does not exist'),
    );
  } else if (planFile.readAsStringSync() != generated.planTable) {
    problems.add(
      Problem(
        'stale-plan',
        '$planTablePath: differs from what the model yields; run write',
      ),
    );
  }
  final String? docPath = model.doc;
  if (docPath != null) {
    final File file = File(docPath);
    if (!file.existsSync()) {
      problems.add(Problem('stale-doc', '$docPath: the file does not exist'));
    } else if (file.readAsStringSync() != _docText(model, lock, analysis)) {
      problems.add(
        Problem(
          'stale-doc',
          '$docPath: differs from what the model yields; run write',
        ),
      );
    }
  }
  problems.addAll(_unreadProblems(model.unread));
  final String? probePath = model.probe;
  if (probePath != null) {
    final (String?, Problem?) probe = _probeText(model, lock);
    final File file = File(probePath);
    if (probe.$2 != null) {
      problems.add(probe.$2!);
    } else if (!file.existsSync()) {
      problems.add(
        Problem('stale-probe', '$probePath: the file does not exist'),
      );
    } else if (file.readAsStringSync() != probe.$1) {
      problems.add(
        Problem(
          'stale-probe',
          '$probePath: differs from what the model yields; run write',
        ),
      );
    }
  }
  _printProblems(problems);
  for (final String notice in <String>[...analysis.generated.notices, ...analysis.derived.notes]) {
    stdout.writeln('support: note: $notice');
  }
  if (problems.isEmpty) {
    stdout.writeln('support: ok');
    return 0;
  }
  stdout.writeln('support: FAIL (${problems.length} problems)');
  return 1;
}

String _summary(WorldReport report) => 'support: ${reportSummary(report)}';

/// Where the plan table is written: the JSON the plan action reads (its
/// contract is in `actions/plan`).
const String planTablePath = 'tool/support.plan.json';

/// The ref of whuppi/ci that the workflow with the block `strangers-rows` calls its
/// plan at, which its rows are written with; null when no generated file has both.
String? _strangersRef(Model model) {
  for (final String path in model.generated) {
    final File file = File(path);
    if (!file.existsSync()) {
      continue;
    }
    final String text = file.readAsStringSync();
    if (blocksIn(text).containsKey('strangers-rows')) {
      final RegExpMatch? use =
          RegExp(r'uses:\s+whuppi/ci/actions/plan@(\S+)').firstMatch(text);
      if (use != null) {
        return use.group(1);
      }
    }
  }
  return null;
}

/// The one step of every job of the strangers' workflow: the row, with the key
/// where the row says it needs it and the pull request's head fetched in the
/// machine by its commit.
String _strangersStepText(Model model, String ref) {
  final ({String folder, String prepare}) source = model.strangersSource;
  final String lines = <String>[
    if (source.folder != '.') '    source-folder: ${source.folder}',
    if (source.prepare.isNotEmpty) '    source-prepare: ${source.prepare}',
  ].map((String line) => '$line\n').join();
  final String text = File(
          '${File.fromUri(Platform.script).parent.parent.path}/data/strangers_step.yml')
      .readAsStringSync();
  return text
      .replaceFirst(RegExp(r'^#[^\n]*\n(#[^\n]*\n)*'), '')
      .replaceAll('{ref}', ref)
      .replaceAll('{source}\n', lines);
}

/// The problems of the strangers' road: with the switch on and rows that need the
/// image key, one generated workflow carries the blocks `strangers-rows`,
/// `runner-labels` and `gate-needs`, and calls the plan of whuppi/ci. Without it a
/// fork's pull request would never run those rows.
List<Problem> _strangersProblems(Model model, Generated generated) {
  final List<String> carriers = <String>[];
  for (final String path in model.generated) {
    final File file = File(path);
    if (!file.existsSync()) {
      continue;
    }
    final Set<String> names = blocksIn(file.readAsStringSync()).keys.toSet();
    if (!names.contains('strangers-rows')) {
      continue;
    }
    carriers.add(path);
    for (final String needed in const <String>['runner-labels', 'gate-needs']) {
      if (!names.contains(needed)) {
        return <Problem>[
          Problem(
            'bad-strangers-block',
            '$path: holds the block strangers-rows and no $needed block; add its marker lines',
          ),
        ];
      }
    }
  }
  if (generated.strangersJobs.isEmpty) {
    return const <Problem>[];
  }
  if (carriers.isEmpty) {
    return <Problem>[
      Problem(
        'bad-strangers-block',
        'rows need the image key and no generated workflow carries the block strangers-rows, so a pull request from a fork would never run them',
      ),
    ];
  }
  if (_strangersRef(model) == null) {
    return <Problem>[
      Problem('bad-strangers-block',
          'the workflow with the block strangers-rows calls no whuppi/ci/actions/plan, whose ref its rows are written with'),
    ];
  }
  return const <Problem>[];
}

/// The problems of the rows written into other workflows (`also_in`,
/// `only_in`): each file named is one of `generated` and carries the block
/// `rows-of-<check>`, no file carries the block of a check that does not name
/// it, and a file with such a block takes the labels of its rows in a
/// `runner-labels` block for its plan job.
List<Problem> _rowsOfProblems(Model model) {
  final Map<String, Set<String>> carried = <String, Set<String>>{};
  for (final String path in model.generated) {
    final File file = File(path);
    if (file.existsSync()) {
      carried[path] = blocksIn(file.readAsStringSync()).keys.toSet();
    }
  }
  final List<Problem> problems = <Problem>[];
  void bad(String text) => problems.add(Problem('bad-rows-block', text));
  for (final Check check in model.checks.values) {
    final String key = check.alsoIn.isNotEmpty ? 'also_in' : 'only_in';
    final String block = 'rows-of-${check.name}';
    for (final String name in <String>[...check.alsoIn, ...check.onlyIn]) {
      final List<String> files = <String>[
        for (final String path in carried.keys)
          if (_fileName(path) == name) path,
      ];
      if (files.isEmpty) {
        bad('checks.${check.name}.$key names $name, and generated: holds no workflow of that name');
      }
      for (final String path in files) {
        if (!carried[path]!.contains(block)) {
          bad('checks.${check.name}.$key names $name, and $path carries no block $block; add its marker lines under the matrix include of the job that runs it');
        }
      }
    }
  }
  for (final MapEntry<String, Set<String>> e in carried.entries) {
    final Iterable<String> rowsOf =
        e.value.where((String name) => name.startsWith('rows-of-'));
    for (final String block in rowsOf) {
      final Check? check = model.checks[block.substring('rows-of-'.length)];
      if (check != null &&
          !check.alsoIn.contains(_fileName(e.key)) &&
          !check.onlyIn.contains(_fileName(e.key))) {
        bad('${e.key} carries the block $block, and checks.${check.name} names this file in neither also_in nor only_in');
      }
    }
    if (rowsOf.isNotEmpty && !e.value.contains('runner-labels')) {
      bad('${e.key}: holds rows of a check and no runner-labels block; put its marker lines in the with: of the plan step');
    }
  }
  return problems;
}

String _fileName(String path) => path.split('/').last;

/// The blocks of the generated file [text] at [path]: the analysis's blocks,
/// the `rows-of-<check>` blocks of the checks that name the file, the
/// `runner-labels` of what the file holds, and the `gate-needs` line that names
/// every job of the file.
Map<String, String> _blocksFor(String path, String text, Generated generated) {
  final Set<String> held = blocksIn(text).keys.toSet();
  final Map<String, List<RunRow>> rowsOf = <String, List<RunRow>>{
    for (final MapEntry<String, List<RunRow>> e in generated.elsewhere.entries)
      if (held.contains('rows-of-${e.key}') &&
          <String>[...e.value.first.alsoIn, ...e.value.first.onlyIn]
              .contains(_fileName(path)))
        e.key: e.value,
  };
  final Set<String> labels = <String>{
    if (held.contains('rows')) ...runnerKeysOf(generated.rowJobs),
    for (final List<RunRow> rows in rowsOf.values)
      for (final RunRow row in rows) runnerKeyOf(row),
  };
  return <String, String>{
    ...generated.blocks,
    for (final MapEntry<String, List<RunRow>> e in rowsOf.entries)
      'rows-of-${e.key}':
          matrixLinesText(e.value, release: isReleaseWorkflow(path)),
    if (rowsOf.isNotEmpty)
      'runner-labels':
          "runner-labels: '${(labels.toList()..sort()).join(' ')}'\n",
    if (held.contains('strangers-rows'))
      'runner-labels': generated.strangersRunnerLabels,
    'gate-needs': gateNeedsLine(text, <String>[
      for (final RowJob job in held.contains('strangers-rows')
          ? generated.strangersJobs
          : generated.rowJobs)
        job.id,
    ]),
  };
}

/// The text of the model's probe file, or a `stale-probe` problem when it
/// cannot be rendered.
(String?, Problem?) _probeText(Model model, Lock? lock) {
  if (lock == null) {
    return (
      null,
      Problem(
        'stale-probe',
        '${model.probe}: the model has no lock to take calls from',
      ),
    );
  }
  try {
    return (renderProbe(model, lock), null);
  } on StateError catch (error) {
    return (null, Problem('stale-probe', '${model.probe}: ${error.message}'));
  }
}

/// Prints the plan table `write` puts in `tool/support.plan.json`, and writes
/// nothing. The table comes from the rows alone, so a model with problems in
/// its verdicts still has one; a lock that does not load stops it.
int _plan(Model model, Map<String, String> runnerLabels) {
  final (Lock?, List<Problem>) loaded = _loadLock(model);
  if (loaded.$2.isNotEmpty) {
    _printProblems(loaded.$2);
    return 2;
  }
  stdout.write(_analyse(model, loaded.$1, runnerLabels).generated.planTable);
  return 0;
}

int _probe(Model model) {
  if (model.probe == null) {
    return _usageError('the model has no probe');
  }
  final (Lock?, List<Problem>) loaded = _loadLock(model);
  if (loaded.$2.isNotEmpty) {
    _printProblems(loaded.$2);
    return 2;
  }
  final (String?, Problem?) probe = _probeText(model, loaded.$1);
  if (probe.$2 != null) {
    _printProblems(<Problem>[probe.$2!]);
    return 2;
  }
  stdout.write(probe.$1);
  return 0;
}

/// Whether a row reads the tracked file [path] for certain: a workflow, or the
/// definition of an action (a row runs the composite actions of this tree).
bool _readByRows(String path) {
  final String name = path.split('/').last;
  return path.startsWith('.github/workflows/') ||
      name == 'action.yml' ||
      name == 'action.yaml';
}

/// The problems of the `unread` list: [unreadPath] must be the file the model
/// yields (absent when the model has no list), and every pattern must match a
/// tracked file by git's own rules.
List<Problem> _unreadProblems(List<String>? unread) {
  final List<Problem> problems = <Problem>[];
  final bool exists = File(unreadPath).existsSync();
  if (unread == null) {
    if (exists) {
      problems.add(
        Problem(
          'stale-unread',
          '$unreadPath: the model has no unread list; delete the file',
        ),
      );
    }
    return problems;
  }
  if (!exists || File(unreadPath).readAsStringSync() != unreadText(unread)) {
    problems.add(
      Problem(
        'stale-unread',
        '$unreadPath: differs from what the model yields; run write',
      ),
    );
  }
  final Directory dir = Directory.systemTemp.createTempSync('unread-patterns-');
  try {
    for (final String pattern in unread) {
      final File one = File('${dir.path}/one.txt')
        ..writeAsStringSync('$pattern\n');
      final List<String> tracked;
      try {
        tracked = trackedMatches(one.path);
      } on StateError catch (error) {
        problems.add(
          Problem(
            'unread-matches-nothing',
            '"$pattern": git could not list the tracked files: ${error.message}',
          ),
        );
        continue;
      }
      final Iterable<String> read = tracked.where(_readByRows);
      if (read.isNotEmpty) {
        problems.add(
          Problem(
            'unread-matches-workflow',
            '"$pattern" matches ${read.first}, which a row reads',
          ),
        );
      } else if (tracked.isEmpty) {
        problems.add(
          Problem(
            'unread-matches-nothing',
            '"$pattern" matches no tracked file',
          ),
        );
      }
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
  return problems;
}

int _doc(Model model, Map<String, String> runnerLabels) {
  final (Lock?, List<Problem>) loaded = _loadLock(model);
  if (loaded.$2.isNotEmpty) {
    _printProblems(loaded.$2);
    return 2;
  }
  stdout.write(
    _docText(model, loaded.$1, _analyse(model, loaded.$1, runnerLabels)),
  );
  return 0;
}

void _printProblems(List<Problem> problems) {
  final Map<String, List<Problem>> byKind = <String, List<Problem>>{};
  for (final Problem problem in problems) {
    byKind.putIfAbsent(problem.kind, () => <Problem>[]).add(problem);
  }
  for (final MapEntry<String, List<Problem>> entry in byKind.entries) {
    for (final Problem problem in entry.value.take(_maxPerKind)) {
      stderr.writeln('ERROR ${problem.kind}: ${problem.message}');
    }
    final int more = entry.value.length - _maxPerKind;
    if (more > 0) {
      stderr.writeln('ERROR ${entry.key}: and $more more');
    }
  }
}

int _write(Model model, Map<String, String> runnerLabels) {
  final (Lock?, List<Problem>) loaded = _loadLock(model);
  if (loaded.$2.isNotEmpty) {
    _printProblems(loaded.$2);
    stdout.writeln('support: nothing written (${loaded.$2.length} problems)');
    return 1;
  }
  final _Analysis analysis = _analyse(model, loaded.$1, runnerLabels);
  final List<Problem> problems = <Problem>[
    ...analysis.derived.problems,
    ...analysis.generated.problems,
    // The steps go into every rows job, so one that cannot work writes nothing.
    ...analysis.problems.where((Problem p) => p.kind == 'row-steps'),
    ..._rowsOfProblems(model),
    ..._strangersProblems(model, analysis.generated),
  ];
  final Map<String, String> changed = <String, String>{};
  for (final String path in model.generated) {
    final String? text = readGenerated(path, problems);
    if (text == null) {
      continue;
    }
    final String after = rewrite(
      text,
      _blocksFor(path, text, analysis.generated),
      problems,
      path,
    );
    if (after != text) {
      changed[path] = after;
    }
  }
  final File planFile = File(planTablePath);
  if (!planFile.existsSync() ||
      planFile.readAsStringSync() != analysis.generated.planTable) {
    changed[planTablePath] = analysis.generated.planTable;
  }
  final String? docPath = model.doc;
  if (docPath != null) {
    final String text = _docText(model, loaded.$1, analysis);
    final File file = File(docPath);
    if (!file.existsSync() || file.readAsStringSync() != text) {
      changed[docPath] = text;
    }
  }
  final String? probePath = model.probe;
  if (probePath != null) {
    final (String?, Problem?) probe = _probeText(model, loaded.$1);
    if (probe.$2 != null) {
      problems.add(probe.$2!);
    } else {
      final File file = File(probePath);
      if (!file.existsSync() || file.readAsStringSync() != probe.$1) {
        changed[probePath] = probe.$1!;
      }
    }
  }
  final List<String>? unread = model.unread;
  final bool unreadStale = unread == null
      ? File(unreadPath).existsSync()
      : !File(unreadPath).existsSync() ||
            File(unreadPath).readAsStringSync() != unreadText(unread);
  if (problems.isNotEmpty) {
    _printProblems(problems);
    stdout.writeln('support: nothing written (${problems.length} problems)');
    return 1;
  }
  for (final MapEntry<String, String> entry in changed.entries) {
    final File file = File(entry.key);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(entry.value);
    stdout.writeln(entry.key);
  }
  if (unread != null && unreadStale) {
    File(unreadPath).parent.createSync(recursive: true);
    File(unreadPath).writeAsStringSync(unreadText(unread));
    stdout.writeln(unreadPath);
  } else if (unread == null && unreadStale) {
    File(unreadPath).deleteSync();
    stdout.writeln(unreadPath);
  }
  for (final String notice in <String>[...analysis.generated.notices, ...analysis.derived.notes]) {
    stdout.writeln('support: note: $notice');
  }
  return 0;
}

int _rows(Model model) {
  final (Lock?, List<Problem>) loaded = _loadLock(model);
  if (loaded.$2.isNotEmpty) {
    _printProblems(loaded.$2);
    return 1;
  }
  final Derived derived = deriveRows(model, loaded.$1);
  for (final RunRow row in derived.rows) {
    stdout.writeln(
      <String>[
        row.name,
        rowClassName(row.rowClass),
        row.runner,
        row.check,
        row.args.isEmpty ? '-' : row.args.join(' '),
        row.keys.isEmpty ? '-' : _keyText(row.keys),
        '${row.timeoutMinutes}',
        row.cells.join(','),
      ].join(' | '),
    );
  }
  _printProblems(derived.problems);
  return derived.problems.isEmpty ? 0 : 1;
}

String _keyText(Map<String, String> keys) => keys.entries
    .map((MapEntry<String, String> e) => '${e.key}: ${e.value}')
    .join(', ');

int _block(Model model, String name) {
  final (Lock?, List<Problem>) loaded = _loadLock(model);
  if (loaded.$2.isNotEmpty) {
    _printProblems(loaded.$2);
    return 1;
  }
  final Derived derived = deriveRows(model, loaded.$1);
  final Generated generated = generateBlocks(
    model,
    derived.rows,
    loaded.$1,
    _pubspecText(model),
    _rowStepsText(model, <Problem>[]),
    _systemReleases(),
  );
  final String? text = generated.blocks[name];
  if (text == null) {
    return _usageError('no block named $name');
  }
  stdout.write(text);
  final List<Problem> problems = <Problem>[
    ...derived.problems,
    ...generated.problems,
  ];
  _printProblems(problems);
  return problems.isEmpty ? 0 : 1;
}

int _suggest(Model model, String worldName) {
  World? world;
  for (final World candidate in model.worlds) {
    if (candidate.name == worldName) {
      world = candidate;
    }
  }
  if (world == null) {
    return _usageError('no world named $worldName');
  }
  final (Lock?, List<Problem>) loaded = _loadLock(model);
  if (loaded.$2.isNotEmpty) {
    _printProblems(loaded.$2);
    return 1;
  }
  final Derived derived = deriveRows(model, loaded.$1);
  final Placement placement = placeRuns(world, derived.rows);
  final List<Cell> cells = suggest(
    world,
    existing(world),
    placement.rowsByCellId.keys.toSet(),
  );
  for (final Cell cell in cells) {
    stdout.writeln(cell.id);
  }
  return 0;
}

int _cell(Model model, String id) {
  final int slash = id.indexOf('/');
  World? world;
  if (slash > 0) {
    for (final World candidate in model.worlds) {
      if (candidate.name == id.substring(0, slash)) {
        world = candidate;
      }
    }
  }
  Cell? cell;
  if (world != null) {
    for (final Cell candidate in combinations(world)) {
      if (candidate.id == id) {
        cell = candidate;
      }
    }
  }
  if (world == null || cell == null) {
    stderr.writeln('support: no such cell: $id');
    return 1;
  }
  for (final Never never in world.never) {
    if (never.at.holds(cell)) {
      stderr.writeln('support: $id does not exist: ${never.why}');
      return 1;
    }
  }

  final (Lock?, List<Problem>) loaded = _loadLock(model);
  if (loaded.$2.isNotEmpty) {
    _printProblems(loaded.$2);
    return 1;
  }
  final Lock? lock = loaded.$1;
  final Check check = model.checks[cell.value(world.checkFactor.name)]!;
  final StringBuffer make = StringBuffer('make ${check.name}');
  final List<String> runner = <String>[];
  final List<String> ranges = <String>[];
  final Map<String, String> keys = Map<String, String>.of(check.keys);
  for (int i = 0; i < world.factors.length; i++) {
    final Factor factor = world.factors[i];
    final String value = cell.values[i];
    switch (factor.from) {
      case FactorSource.check:
        break;
      case FactorSource.runner:
        runner.add('${factor.name}=$value');
      case FactorSource.free:
        final String? arg = factor.arg;
        if (arg != null && value != factor.values.first.name) {
          make.write(' $arg=$value');
        }
    }
    if (factor.from == FactorSource.check) {
      continue;
    }
    final String? rangeName = rangeNameFor(factor, cell.value);
    final RangeFacts? facts = rangeName == null
        ? null
        : lock?.ranges[rangeName];
    for (final MapEntry<String, String> entry
        in factor.valueNamed(value).keysFor(cell.value).entries) {
      final String? filled = fillForRange(model, lock, rangeName, entry.value);
      if (filled == null) {
        _printProblems(<Problem>[
          noNumber(model, lock, rangeName, entry.value, id)!,
        ]);
        return 1;
      }
      keys[entry.key] = refineKey(keys[entry.key], filled) ?? filled;
    }
    final String? number = switch (value) {
      'floor' =>
        rangeName == null ? null : effectiveFloor(model, lock, rangeName),
      'newest' => facts?.newest,
      _ => null,
    };
    if (facts != null && number != null && lock != null) {
      final String phrase = supportedPhrase(model, lock, rangeName!, facts);
      ranges.add('range: ${factor.name}=$value is $number of "$phrase"');
    }
  }
  stdout.writeln(make);
  if (runner.isNotEmpty) {
    stdout.writeln('runner: ${runner.join(', ')}');
  }
  if (keys.isNotEmpty) {
    stdout.writeln('keys: ${_keyText(keys)}');
  }
  ranges.forEach(stdout.writeln);
  return 0;
}
