/// The rules of `check`, and the package they read: its documents, its sample
/// files and its tests, as git lists them.
library;

import 'dart:convert';
import 'dart:io';

import 'fences.dart';
import 'regions.dart';

const String samplesFolder = 'test/doc_samples';
const int _maxColumns = 80;
const String _neverClosed = 'this fence is never closed.';

/// The tool cannot do its work: a wrong argument, a missing program or a file
/// it cannot read. The program exits with 2.
final class ToolError implements Exception {
  const ToolError(this.message);

  final String message;
}

/// One refusal: where it is, and what is wrong with the edit that fixes it.
final class Finding implements Comparable<Finding> {
  const Finding(this.path, this.line, this.message, {this.label});

  final String path;
  final int line;
  final String message;

  /// The sample the finding is about, when [path] is a document.
  final String? label;

  @override
  int compareTo(Finding other) {
    final byPath = path.compareTo(other.path);
    return byPath != 0 ? byPath : line.compareTo(other.line);
  }

  @override
  String toString() =>
      '$path:$line${label == null ? '' : ' ($label)'}: $message';
}

/// The file and region a fence names.
final class SampleSource {
  const SampleSource(this.path, this.region);

  /// The path from the package root.
  final String path;
  final String? region;

  String get label {
    final name = path.split('/').last;
    return region == null ? name : '$name#$region';
  }

  @override
  String toString() => region == null ? path : '$path#$region';
}

/// A document and what its comments say about its fences.
final class SampleDocument {
  SampleDocument(this.markdown, {required this.hasByteOrderMark}) {
    for (final note in markdown.notes) {
      if (note.reason!.isEmpty) continue;
      if (note.wholeDocument) {
        if (note.word == 'shown') allShown ??= note;
        if (note.word == 'layout free') layoutFree ??= note;
      } else if (note.word == 'shown') {
        _shown[note.line + 1] = note;
      }
    }
  }

  final MarkdownDocument markdown;

  /// Whether the file starts with a byte order mark, which a write keeps.
  final bool hasByteOrderMark;

  /// The comment that says that no Dart fence here is proven.
  Note? allShown;

  /// The comment that lifts the layout rule here.
  Note? layoutFree;

  /// Each `sample: shown` comment, by the line under it.
  final Map<int, Note> _shown = {};

  String get path => markdown.path;

  /// Why [fence] is shown and not proven, or null.
  Note? shown(Fence fence) => _shown[fence.openLine] ?? allShown;

  /// The source that [fence] names, or null when it names none that can be
  /// read. A leading `/` starts at the package root, any other path at the
  /// document's folder.
  SampleSource? source(Fence fence) {
    final example = fence.example;
    if (!fence.isDart || example == null) return null;
    final hash = example.indexOf('#');
    final path = hash < 0 ? example : example.substring(0, hash);
    final folder = this.path.split('/')..removeLast();
    final parts = <String>[if (!path.startsWith('/')) ...folder];
    for (final part in path.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..' && parts.isNotEmpty && parts.last != '..') {
        parts.removeLast();
      } else {
        parts.add(part);
      }
    }
    return SampleSource(
      parts.join('/'),
      hash < 0 ? null : example.substring(hash + 1),
    );
  }
}

/// The package in the current folder.
final class Package {
  Package._(this.documents, this._files);

  /// Reads the package. [only] names the documents to judge; every document is
  /// read whatever it holds, since a region may be quoted in any of them.
  factory Package.read({List<String> only = const []}) {
    final tracked = _gitFiles(
      const [],
    ).where((path) => path.endsWith('.md') && File(path).existsSync()).toList();
    if (tracked.isEmpty) {
      throw const ToolError(
        'git lists no Markdown document here. Run from the package root.',
      );
    }
    final package = Package._(
      [for (final path in tracked) _readDocument(path)],
      _gitFiles(const ['--cached', '--others', '--exclude-standard'])
          .where((path) => !path.split('/').contains('.dart_tool'))
          .where((path) => File(path).existsSync())
          .toSet(),
    );
    final names = [
      for (final path in only) path.startsWith('./') ? path.substring(2) : path,
    ];
    for (final name in names) {
      if (!tracked.contains(name)) {
        throw ToolError('$name is no Markdown document that git tracks here.');
      }
    }
    package.selected.addAll(
      names.isEmpty
          ? package.documents
          : package.documents.where((doc) => names.contains(doc.path)),
    );
    return package;
  }

  final List<SampleDocument> documents;

  /// The documents that `--only` leaves to judge.
  final List<SampleDocument> selected = [];

  /// Every file git tracks or would add, so that a path is right in its case
  /// on every system.
  final Set<String> _files;
  final Map<String, DartText> _dart = {};

  DartText dart(String path) => _dart[path] ??= DartText(_readText(path).$1);

  /// The Dart files under [folder], in path order.
  List<String> dartFiles(String folder) =>
      _files
          .where(
            (path) => path.startsWith('$folder/') && path.endsWith('.dart'),
          )
          .toList()
        ..sort();

  /// Every finding, in the order of file and line.
  List<Finding> check() {
    final findings = <Finding>[
      for (final document in selected) ..._checkDocument(document),
    ];
    final samples = dartFiles(samplesFolder);
    final read = {
      ...samples,
      for (final document in selected)
        for (final fence in document.markdown.fences)
          if (document.source(fence) case final SampleSource source
              when _missing(source) == null)
            source.path,
    };
    for (final path in read) {
      for (final problem in dart(path).regionProblems) {
        findings.add(Finding(path, problem.line, problem.message));
      }
    }
    findings
      ..addAll(_checkQuoted(samples))
      ..addAll(_checkRuns());
    return _sorted(findings);
  }

  /// The new body of each fence in the selected documents that differs from its
  /// file, and what keeps a fence with a source from being filled.
  (Map<SampleDocument, Map<Fence, List<String>>>, List<Finding>) fills() {
    final fills = <SampleDocument, Map<Fence, List<String>>>{};
    final findings = <Finding>{};
    for (final document in selected) {
      for (final fence in document.markdown.fences) {
        final source = document.source(fence);
        if (source == null) {
          if (fence.hasExample) {
            findings.addAll(_checkSource(document, fence));
          }
          continue;
        }
        final problem = fence.closeLine == null
            ? Finding(document.path, fence.openLine, _neverClosed)
            : _sourceProblem(document, fence, source);
        if (problem != null) {
          findings.add(problem);
          continue;
        }
        final file = dart(source.path);
        if (file.brokenRegions.contains(source.region)) {
          findings.add(
            Finding(
              document.path,
              fence.openLine,
              'the markers of the region `${source.region}` in ${source.path} '
              'do not pair. `check` names each one.',
            ),
          );
          continue;
        }
        final lines = file.sample(source.region).lines;
        if (_firstDifference(fence.body, lines) != null) {
          (fills[document] ??= {})[fence] = lines;
        }
      }
    }
    return (fills, _sorted(findings.toList()));
  }

  /// What is shown and not proven, where the layout is free, and which lines of
  /// a file a page does not show: printed by every run.
  String summary() {
    final shown = <String>[];
    final free = <String>[];
    final hidden = <String>{};
    var fences = 0;
    var sourced = 0;
    for (final document in selected) {
      final path = document.path;
      final layout = document.layoutFree;
      if (layout != null) free.add('$path:${layout.line}: ${layout.reason}');
      for (final fence in document.markdown.fences) {
        if (!fence.isDart) continue;
        fences++;
        final source = document.source(fence);
        if (source == null) {
          final note = document.shown(fence);
          if (note != null && !fence.hasExample) {
            shown.add('$path:${fence.openLine}: ${note.reason}');
          }
          continue;
        }
        sourced++;
        if (_missing(source) != null) continue;
        final file = dart(source.path);
        if (file.brokenRegions.contains(source.region)) continue;
        for (final line in file.sample(source.region).hidden) {
          final code = file.lines[line - 1].trim();
          hidden.add('${source.path}:$line: $code');
        }
      }
    }
    final out = StringBuffer();
    void list(String title, Iterable<String> lines) {
      if (lines.isEmpty) {
        out.writeln('$title: none');
        return;
      }
      out.writeln('$title:');
      for (final line in lines) {
        out.writeln('  $line');
      }
    }

    list('Shown and not proven', shown);
    if (free.isNotEmpty) list('Documents with a free layout', free);
    list('Lines hidden from a page', hidden);
    out.write(
      'doc_samples: ${_count(selected.length, 'document')}, '
      '${_count(fences, 'dart fence')}, $sourced with a source, '
      '${shown.length} shown',
    );
    return out.toString();
  }

  /// How far [fence] is proven, by the folder of its file.
  String level(SampleDocument document, Fence fence) {
    if (!fence.isDart) return 'not dart';
    final path = document.source(fence)?.path;
    if (path == null) {
      return document.shown(fence) != null && !fence.hasExample
          ? 'shown'
          : 'unproven';
    }
    for (final MapEntry(key: folder, value: level) in _levels.entries) {
      if (path.startsWith('$folder/')) return level;
    }
    return 'unproven';
  }

  List<Finding> _checkDocument(SampleDocument document) {
    final path = document.path;
    final fences = document.markdown.fences;
    final findings = _checkNotes(document);
    for (final fence in fences) {
      final line = fence.openLine;
      if (fence.closeLine == null) {
        findings.add(Finding(path, line, _neverClosed));
      }
      if (fence.language.isEmpty) {
        findings.add(
          Finding(
            path,
            line,
            'a fence with no language. Name one after the backticks: `dart`, '
            '`yaml`, `sh`, or `text` for plain text.',
          ),
        );
      } else if (_plainText.contains(fence.language) && _holdsDart(fence)) {
        findings.add(
          Finding(
            path,
            line,
            'a `${fence.language}` fence that holds Dart: it has an import '
            'line and an `await`. Its language must be `dart`.',
          ),
        );
      }
      if (fence.isDart || fence.hasExample) {
        findings.addAll(_checkSource(document, fence));
      }
      if (fence.isDart && document.layoutFree == null) {
        findings.addAll(_checkLayout(document, fence));
      }
    }
    return findings;
  }

  List<Finding> _checkNotes(SampleDocument document) {
    final findings = <Finding>[];
    final seen = <String>{};
    for (final note in document.markdown.notes) {
      void refuse(String message) =>
          findings.add(Finding(document.path, note.line, message));
      final name = note.wholeDocument ? 'samples' : 'sample';
      final word = note.word;
      if (word == null || (word == 'layout free' && !note.wholeDocument)) {
        refuse(
          'the tool does not know this comment. On one line, it is one of:\n'
          '    <!-- sample: shown, <reason> -->\n'
          '    <!-- samples: shown, <reason> -->\n'
          '    <!-- samples: layout free, <reason> -->',
        );
      } else if (note.reason!.isEmpty) {
        refuse(
          '`$name: $word` with no reason. '
          'Write `<!-- $name: $word, <reason> -->`.',
        );
      } else if (note.wholeDocument) {
        if (!seen.add(word)) {
          refuse('a second `samples: $word`. A document says it once.');
        }
      } else {
        final fence = document.markdown.fences
            .where((fence) => fence.openLine == note.line + 1)
            .firstOrNull;
        if (fence == null) {
          refuse(
            'no fence follows this comment. '
            'It stands on the line above the fence it speaks for.',
          );
        } else if (!fence.isDart) {
          refuse(
            'this comment speaks for a dart fence, and the fence under it is '
            'not one. Delete the comment.',
          );
        } else if (fence.hasExample) {
          refuse(
            'the fence under this comment has a source, so it is proven. '
            'Delete the comment or the source.',
          );
        }
      }
    }
    return findings;
  }

  List<Finding> _checkSource(SampleDocument document, Fence fence) {
    final path = document.path;
    final line = fence.openLine;
    if (!fence.isDart) {
      return [
        Finding(
          path,
          line,
          'a fence with an `@example` that is not `dart`. '
          'Only a dart fence has a source.',
        ),
      ];
    }
    final source = document.source(fence);
    if (source == null) {
      if (fence.hasExample) {
        return [
          Finding(
            path,
            line,
            'the tool cannot read this source. After `dart` the fence line '
            'holds `@example <path>` or `@example <path>#<region>`, and '
            'nothing more.',
          ),
        ];
      }
      if (document.shown(fence) != null) return const [];
      return [
        Finding(
          path,
          line,
          'a dart sample has no source.\n'
          '  Put its code in a region of a file under $samplesFolder/ and name '
          'it on the fence:\n'
          '    ```dart @example /$samplesFolder/<file>.dart#<region>\n'
          '  or say on the line above the fence why it is not proven:\n'
          '    <!-- sample: shown, <reason> -->',
        ),
      ];
    }
    final problem = _sourceProblem(document, fence, source);
    if (problem != null) return [problem];
    final file = dart(source.path);
    // The file's own finding names the markers that do not pair.
    if (file.brokenRegions.contains(source.region)) return const [];
    final lines = file.sample(source.region).lines;
    final at = _firstDifference(fence.body, lines);
    if (at == null) return const [];
    return [
      Finding(
        path,
        at < fence.body.length
            ? line + 1 + at
            : fence.closeLine ?? line + fence.body.length,
        'the sample differs from $source\n'
        '  page:  ${_lineAt(fence.body, at)}\n'
        '  file:  ${_lineAt(lines, at)}\n'
        '  The file is the home of this code. Edit the file, then run '
        '`make doc-samples-write`.',
      ),
    ];
  }

  /// Why [source] gives [fence] no text, or null when it does.
  Finding? _sourceProblem(
    SampleDocument document,
    Fence fence,
    SampleSource source,
  ) {
    var message = _missing(source);
    if (message == null &&
        !dart(source.path).brokenRegions.contains(source.region)) {
      final lines = dart(source.path).sample(source.region).lines;
      if (lines.any(fence.closedBy)) {
        message =
            '$source has a line that closes this fence. '
            'Make both fence lines longer.';
      }
    }
    return message == null
        ? null
        : Finding(document.path, fence.openLine, message);
  }

  /// Why [source] is no source, or null when it is one.
  String? _missing(SampleSource source) {
    final path = source.path;
    if (!_levels.keys.any((folder) => path.startsWith('$folder/'))) {
      return '$path is no place for a sample. '
          'A source is under $samplesFolder/, example/ or lib/.';
    }
    if (!path.endsWith('.dart')) return '$path is not a Dart file.';
    if (!_files.contains(path)) {
      return '$path does not exist, or git ignores it.';
    }
    final region = source.region;
    final file = dart(path);
    if (region == null ||
        file.regions.contains(region) ||
        file.brokenRegions.contains(region)) {
      return null;
    }
    return '$path has no region `$region`. ${file.regions.isEmpty ? 'It has '
              'no regions.' : 'Its regions: ${file.regions.join(', ')}.'}';
  }

  List<Finding> _checkLayout(SampleDocument document, Fence fence) {
    final findings = <Finding>[];
    final label = document.source(fence)?.label;
    void refuse(int index, String message) => findings.add(
      Finding(document.path, fence.openLine + 1 + index, message, label: label),
    );
    for (final (index, line) in fence.body.indexed) {
      final columns = line.runes.length;
      if (columns > _maxColumns) {
        refuse(
          index,
          '$columns columns; a sample line has at most $_maxColumns.',
        );
      }
    }
    for (final index in DartText(fence.body.join('\n')).trailingComments) {
      refuse(
        index,
        'a comment after code. Put the comment on a line of its own, above '
        'the code.',
      );
    }
    return findings;
  }

  List<Finding> _checkQuoted(List<String> samples) {
    final quoted = {
      for (final document in documents)
        for (final fence in document.markdown.fences)
          document.source(fence)?.toString(),
    };
    return [
      for (final path in samples)
        for (final region in dart(path).regions)
          if (!quoted.contains('$path#$region') &&
              !dart(path).brokenRegions.contains(region))
            Finding(
              path,
              dart(path).regionLine(region),
              'no document quotes the region `$region`. Quote it or delete it.',
            ),
    ];
  }

  List<Finding> _checkRuns() {
    final names = {
      for (final path in dartFiles('test'))
        if (!path.startsWith('$samplesFolder/'))
          for (final name in _names.allMatches(dart(path).code)) name.group(0),
    };
    return [
      for (final path in dartFiles('$samplesFolder/run'))
        for (final function in dart(path).topLevelFunctions)
          if (!names.contains(function.name))
            Finding(
              path,
              function.line,
              'no test names `${function.name}`. '
              'A sample under run/ is called by a test.',
            ),
    ];
  }
}

/// What the folder of a sample's file says about its proof. An inner folder
/// stands before the one it is in.
const Map<String, String> _levels = {
  '$samplesFolder/run': 'runs',
  '$samplesFolder/web': 'web',
  samplesFolder: 'compiles',
  'example': 'example',
  'lib': 'library',
};

/// The languages that name none, so that Dart could hide in their fences.
const Set<String> _plainText = {'text', 'txt', 'plain', 'plaintext'};

final RegExp _names = RegExp(r'[A-Za-z_$][A-Za-z0-9_$]*');

bool _holdsDart(Fence fence) =>
    fence.body.any((line) => line.trimLeft().startsWith("import '")) &&
    fence.body.any((line) => line.contains('await '));

int? _firstDifference(List<String> page, List<String> file) {
  final shorter = page.length < file.length ? page.length : file.length;
  for (var i = 0; i < shorter; i++) {
    if (page[i] != file[i]) return i;
  }
  return page.length == file.length ? null : shorter;
}

String _lineAt(List<String> lines, int index) {
  if (index >= lines.length) return '(no line)';
  return lines[index].isEmpty ? '(an empty line)' : lines[index];
}

String _count(int count, String noun) => '$count $noun${count == 1 ? '' : 's'}';

/// In the order of file and line; findings of one line keep their order.
List<Finding> _sorted(List<Finding> findings) {
  final indexed = findings.indexed.toList()
    ..sort((a, b) {
      final byPlace = a.$2.compareTo(b.$2);
      return byPlace != 0 ? byPlace : a.$1.compareTo(b.$1);
    });
  return [for (final (_, finding) in indexed) finding];
}

SampleDocument _readDocument(String path) {
  final (text, hasByteOrderMark) = _readText(path);
  return SampleDocument(
    MarkdownDocument(path, text),
    hasByteOrderMark: hasByteOrderMark,
  );
}

(String, bool) _readText(String path) {
  try {
    final bytes = File(path).readAsBytesSync();
    final marked =
        bytes.length > 2 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF;
    return (utf8.decode(marked ? bytes.sublist(3) : bytes), marked);
  } on FileSystemException catch (error) {
    throw ToolError('cannot read $path: ${error.message}');
  } on FormatException {
    throw ToolError('cannot read $path: it is not UTF-8 text.');
  }
}

/// The files `git ls-files` lists under the current folder.
List<String> _gitFiles(List<String> options) {
  final ProcessResult result;
  try {
    result = Process.runSync(
      'git',
      ['ls-files', '-z', ...options],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
  } on ProcessException catch (error) {
    throw ToolError('cannot run git: ${error.message}');
  }
  if (result.exitCode != 0) {
    throw ToolError('git cannot list the files: ${result.stderr}'.trim());
  }
  final paths = (result.stdout as String).split('\x00');
  return {...paths.where((path) => path.isNotEmpty)}.toList();
}
