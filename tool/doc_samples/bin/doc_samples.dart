/// The doc-samples tool: holds every Dart sample of a package's documents equal
/// to a region of a Dart file that the package's own checks prove.
///
/// Run from the package root. The commands and the rules are in the README
/// beside this folder. Exits 0 when clean, 1 on findings, and 2 on a usage
/// error or when the tool cannot do its work.
library;

import 'dart:convert';
import 'dart:io';

import '../lib/src/rules.dart';
import '../lib/src/web.dart';

const String _usage =
    'usage: doc_samples <command>\n'
    '  check [--only <doc>...]\n'
    '  write [--dry-run] [--only <doc>...]\n'
    '  list [--json]\n'
    '  web';

Future<void> main(List<String> args) async {
  try {
    exitCode = await _run(args);
  } on ToolError catch (error) {
    stderr.writeln('doc_samples: ${error.message}');
    exitCode = 2;
  }
}

Future<int> _run(List<String> args) async {
  if (args.isEmpty) throw const ToolError(_usage);
  final options = args.sublist(1);
  switch (args.first) {
    case 'check':
      final (_, only) = _parse(options, flags: const {}, takesOnly: true);
      return _check(only);
    case 'write':
      final (flags, only) = _parse(
        options,
        flags: const {'--dry-run'},
        takesOnly: true,
      );
      return _write(only, dryRun: flags.isNotEmpty);
    case 'list':
      final (flags, _) = _parse(options, flags: const {'--json'});
      return _list(json: flags.isNotEmpty);
    case 'web':
      _parse(options, flags: const {});
      final paths = Package.read().dartFiles('$samplesFolder/web');
      if (!await buildForWeb(paths)) return 1;
      stdout.writeln(
        'doc_samples: $samplesFolder/web/ compiles, '
        '${paths.length} file${paths.length == 1 ? '' : 's'}',
      );
      return 0;
    default:
      throw ToolError('no command `${args.first}`\n$_usage');
  }
}

/// The flags given and the documents after `--only`.
(Set<String>, List<String>) _parse(
  List<String> options, {
  required Set<String> flags,
  bool takesOnly = false,
}) {
  final given = <String>{};
  final only = <String>[];
  for (var i = 0; i < options.length; i++) {
    final option = options[i];
    if (flags.contains(option)) {
      given.add(option);
    } else if (takesOnly && option == '--only') {
      final before = only.length;
      while (i + 1 < options.length && !options[i + 1].startsWith('--')) {
        only.add(options[++i]);
      }
      if (only.length == before) {
        throw const ToolError('--only needs a document\n$_usage');
      }
    } else {
      throw ToolError('no option `$option` here\n$_usage');
    }
  }
  return (given, only);
}

int _check(List<String> only) {
  final package = Package.read(only: only);
  return _report(package, package.check());
}

int _write(List<String> only, {required bool dryRun}) {
  final package = Package.read(only: only);
  final (fills, findings) = package.fills();
  for (final MapEntry(key: document, value: bodies) in fills.entries) {
    if (dryRun) {
      stdout.write(document.markdown.diff(bodies));
      continue;
    }
    final mark = document.hasByteOrderMark ? '\uFEFF' : '';
    try {
      File(
        document.path,
      ).writeAsStringSync('$mark${document.markdown.fill(bodies)}');
    } on FileSystemException catch (error) {
      throw ToolError('cannot write ${document.path}: ${error.message}');
    }
    for (final fence in bodies.keys) {
      stdout.writeln(
        '${document.path}:${fence.openLine}: '
        'filled from ${document.source(fence)}',
      );
    }
  }
  final code = _report(package, findings);
  if (!dryRun || fills.isEmpty) return code;
  final count = fills.values.expand((bodies) => bodies.keys).length;
  stdout.writeln(
    '$count fence${count == 1 ? '' : 's'} would change. '
    'Run `write` without --dry-run to fill them.',
  );
  return 1;
}

int _report(Package package, List<Finding> findings) {
  for (final finding in findings) {
    stdout.writeln('$finding\n');
  }
  stdout
    ..write(package.summary())
    ..writeln(
      '; ${findings.isEmpty ? 'no' : findings.length} '
      'finding${findings.length == 1 ? '' : 's'}',
    );
  return findings.isEmpty ? 0 : 1;
}

int _list({required bool json}) {
  final package = Package.read();
  final fences = [
    for (final document in package.documents)
      for (final fence in document.markdown.fences)
        () {
          final source = document.source(fence);
          return {
            'document': document.path,
            'line': fence.openLine,
            'language': fence.language,
            'source': source?.path,
            'region': source?.region,
            'level': package.level(document, fence),
            'text': fence.body.map((line) => '$line\n').join(),
          };
        }(),
  ];
  if (json) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(fences));
    return 0;
  }
  for (final fence in fences) {
    final region = fence['region'];
    stdout.writeln(
      [
        '${fence['document']}:${fence['line']}',
        fence['language'],
        fence['level'],
        if (fence['source'] != null)
          '${fence['source']}${region == null ? '' : '#$region'}',
      ].join('  '),
    );
  }
  return 0;
}
