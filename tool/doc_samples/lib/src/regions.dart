/// Reads a Dart file as text: its comments, its regions, its hidden lines and
/// the names of its top-level functions. No analyzer, so a page's fragment is
/// read the same way as a whole file.
library;

/// A problem of a file's own region markers.
typedef RegionProblem = ({int line, String message});

/// The lines a page shows, and the lines of the file it leaves out by `#hide`.
typedef Sample = ({List<String> lines, List<int> hidden});

/// Dart code, split into lines and read once.
final class DartText {
  DartText(String text) : this._(text.replaceAll('\r\n', '\n'));

  DartText._(String text) : lines = text.split('\n') {
    // The text after the last newline is no line of the file.
    if (lines.last.isEmpty) lines.removeLast();
    _scan(text);
    _readRegions();
  }

  final List<String> lines;

  /// The code with every comment and every string's text turned into spaces.
  /// Quotes and the code of an interpolation stay, and so does each position.
  late final String code;

  /// The column at which a `//` comment starts, by line index.
  final Map<int, int> _comments = {};

  /// Each closed region's parts: the index of its first line and of its end.
  final Map<String, List<(int, int)>> _regions = {};
  final Map<String, int> _regionLines = {};

  /// Region names whose markers do not pair, so that their text is unknown.
  final Set<String> brokenRegions = {};
  final List<RegionProblem> regionProblems = [];
  final Set<int> _markers = {};
  final Set<int> _hidden = {};

  Iterable<String> get regions => _regions.keys;

  /// The line of [region]'s first marker, counted from 1.
  int regionLine(String region) => _regionLines[region]! + 1;

  /// The indexes of the lines that hold code and then a `//` comment.
  Iterable<int> get trailingComments {
    final codeLines = code.split('\n');
    return _comments.keys.where((i) => codeLines[i].trim().isNotEmpty);
  }

  /// What a page shows of [region], or of the whole file when it is null.
  ///
  /// Marker lines and hidden lines go first. Then each part of the region loses
  /// the indentation its own lines share, and the parts are joined.
  Sample sample(String? region) {
    final parts = region == null ? [(0, lines.length)] : _regions[region]!;
    final shown = <String>[];
    final hidden = <int>[];
    for (final (start, end) in parts) {
      final part = <String>[];
      for (var i = start; i < end; i++) {
        if (_markers.contains(i)) continue;
        if (_hidden.contains(i)) {
          hidden.add(i + 1);
        } else {
          part.add(lines[i]);
        }
      }
      shown.addAll(_dedent(part));
    }
    return (lines: shown, hidden: hidden);
  }

  void _readRegions() {
    final codeLines = code.split('\n');
    final open = <(String, int)>[];
    void problem(int index, String message) =>
        regionProblems.add((line: index + 1, message: message));

    for (final MapEntry(key: i, value: column) in _comments.entries) {
      final comment = lines[i].substring(column);
      if (_hidePattern.hasMatch(comment)) _hidden.add(i);
      if (codeLines[i].trim().isNotEmpty) continue;
      final marker = _markerPattern.firstMatch(comment);
      if (marker == null) continue;
      _markers.add(i);
      final name = marker.group(2) ?? '';
      if (marker.group(1) == 'region') {
        if (name.isEmpty) {
          problem(i, 'a region with no name. Write `// #region <name>`.');
        } else if (open.any((region) => region.$1 == name)) {
          brokenRegions.add(name);
          problem(
            i,
            'the region `$name` is opened again before it is closed. '
            'Close the first part with `// #endregion`.',
          );
        } else {
          _regionLines.putIfAbsent(name, () => i);
        }
        open.add((name, i));
        continue;
      }
      final index = name.isEmpty
          ? open.length - 1
          : open.lastIndexWhere((region) => region.$1 == name);
      if (index < 0) {
        if (name.isNotEmpty) brokenRegions.add(name);
        problem(
          i,
          name.isEmpty
              ? 'an `#endregion` that closes nothing: no region is open here.'
              : 'an `#endregion` for `$name`, which is not open here.',
        );
        continue;
      }
      final (closed, start) = open.removeAt(index);
      if (closed.isNotEmpty) {
        _regions.putIfAbsent(closed, () => []).add((start + 1, i));
      }
    }
    for (final (name, start) in open) {
      if (name.isEmpty) continue;
      brokenRegions.add(name);
      problem(
        start,
        'the region `$name` is never closed. '
        'Write `// #endregion` after its last line.',
      );
    }
    // Two parts that nest are closed inside out; a page reads in file order.
    for (final parts in _regions.values) {
      parts.sort((a, b) => a.$1.compareTo(b.$1));
    }
  }

  void _scan(String text) {
    final out = StringBuffer();
    final stack = <_Frame>[_Frame.code()];
    var line = 0;
    var lineStart = 0;
    var i = 0;

    // Writes the character at i as itself or as a space, and moves on.
    void take({required bool keep}) {
      final char = text[i];
      if (char == '\n') {
        line++;
        lineStart = i + 1;
      }
      out.write(keep || char == '\n' ? char : ' ');
      i++;
    }

    void takeAll(int count, {required bool keep}) {
      for (var n = 0; n < count && i < text.length; n++) {
        take(keep: keep);
      }
    }

    while (i < text.length) {
      final frame = stack.last;
      final char = text[i];
      final quote = frame.quote;
      if (quote != null) {
        if (char == '\n' && quote.length == 1) {
          // A string that its line does not close ends there, as in a sketch.
          stack.removeLast();
          take(keep: true);
        } else if (char == r'\' && !frame.raw) {
          takeAll(2, keep: false);
        } else if (text.startsWith(quote, i)) {
          stack.removeLast();
          takeAll(quote.length, keep: true);
        } else if (!frame.raw && text.startsWith(r'${', i)) {
          stack.add(_Frame.code());
          take(keep: false);
          take(keep: true);
        } else {
          take(keep: false);
        }
      } else if (text.startsWith('//', i)) {
        _comments[line] = i - lineStart;
        while (i < text.length && text[i] != '\n') {
          take(keep: false);
        }
      } else if (text.startsWith('/*', i)) {
        var depth = 0;
        do {
          if (text.startsWith('/*', i)) {
            depth++;
            takeAll(2, keep: false);
          } else if (text.startsWith('*/', i)) {
            depth--;
            takeAll(2, keep: false);
          } else {
            take(keep: false);
          }
        } while (depth > 0 && i < text.length);
      } else if (char == "'" || char == '"') {
        final raw =
            i > 0 &&
            text[i - 1] == 'r' &&
            (i == 1 || !_nameChar.hasMatch(text[i - 2]));
        final string = text.startsWith(char * 3, i) ? char * 3 : char;
        stack.add(_Frame.string(string, raw: raw));
        takeAll(string.length, keep: true);
      } else {
        if (char == '{') frame.depth++;
        if (char == '}') {
          if (frame.depth == 0 && stack.length > 1) {
            stack.removeLast();
          } else {
            frame.depth--;
          }
        }
        take(keep: true);
      }
    }
    code = out.toString();
  }

  /// Every top-level function of the file, with the line of its name.
  late final List<({String name, int line})> topLevelFunctions = _functions();

  List<({String name, int line})> _functions() {
    final found = <({String name, int line})>[];
    // The declaration's text up to its body, with everything inside its
    // brackets turned into spaces, so that only top-level words are left.
    var header = StringBuffer();
    var start = 0;
    var depth = 0;
    var inHeader = true;
    var inBlock = false;

    void endHeader() {
      if (!inHeader) return;
      inHeader = false;
      var text = header.toString();
      while (_typeArguments.hasMatch(text)) {
        text = text.replaceAllMapped(
          _typeArguments,
          (match) => ' ' * match.group(0)!.length,
        );
      }
      final match = _functionPattern.firstMatch(text);
      if (match == null) return;
      final name = match.group(1)!;
      final before = text.substring(0, match.start);
      if (name == 'Function' || _typeWord.hasMatch(before)) return;
      final above = code.substring(0, start + match.start);
      found.add((name: name, line: '\n'.allMatches(above).length + 1));
    }

    void next(int index) {
      header = StringBuffer();
      start = index;
      inHeader = true;
      inBlock = false;
    }

    for (var i = 0; i < code.length; i++) {
      final char = code[i];
      if (depth == 0 && inHeader) {
        final arrow = char == '=';
        if (char == '{' || char == ';' || arrow) endHeader();
        if (char == '{') inBlock = true;
      }
      if ('([{'.contains(char)) {
        if (inHeader) header.write(depth == 0 ? char : ' ');
        depth++;
      } else if (')]}'.contains(char)) {
        depth--;
        if (inHeader) header.write(depth == 0 ? char : ' ');
        if (depth == 0 && char == '}' && inBlock) next(i + 1);
      } else {
        if (inHeader) header.write(depth == 0 || char == '\n' ? char : ' ');
        if (depth == 0 && char == ';') next(i + 1);
      }
    }
    return found;
  }
}

final RegExp _nameChar = RegExp(r'[A-Za-z0-9_$]');
final RegExp _markerPattern = RegExp(
  r'^//\s*#(region|endregion)(?:$|\s+(.*?)\s*$)',
);
final RegExp _hidePattern = RegExp(r'//\s*#hide\s*$');
final RegExp _typeWord = RegExp(r'\b(class|mixin|enum|extension|typedef)\b');

final RegExp _typeArguments = RegExp('<[^<>]*>');

/// A name, its parameters and at most a body's modifier, at the end of a
/// declaration's header.
final RegExp _functionPattern = RegExp(
  r'([A-Za-z_$][A-Za-z0-9_$]*)\s*\(\s*\)\s*(?:async\*?|sync\*)?\s*$',
);

List<String> _dedent(List<String> lines) {
  String? common;
  for (final line in lines) {
    if (line.trim().isEmpty) continue;
    final indent = line.substring(0, line.length - line.trimLeft().length);
    if (common == null) {
      common = indent;
      continue;
    }
    var same = 0;
    while (same < common.length &&
        same < indent.length &&
        common[same] == indent[same]) {
      same++;
    }
    common = common.substring(0, same);
  }
  return [
    for (final line in lines)
      line.trim().isEmpty ? '' : line.substring(common!.length),
  ];
}

/// What the scan stands in: code, or a string with its closing quote.
final class _Frame {
  _Frame.code() : quote = null, raw = false;
  _Frame.string(String this.quote, {required this.raw});

  final String? quote;
  final bool raw;

  /// The braces open in this code; an interpolation ends at the next one.
  int depth = 0;
}
