/// Reads the code fences and the sample comments of a Markdown document, fills
/// a fence with new code, and prints what a fill would change as a diff.
///
/// A fence is read where CommonMark renders one: three or more backticks or
/// tildes, in a list item or a block quote too. A fence inside an HTML comment
/// is not one.
library;

/// One code fence. Line numbers count from 1.
final class Fence {
  Fence._(this.openLine, this.info, this._marker, this._container);

  final int openLine;

  /// The line of the closing fence, or null when the fence is never closed.
  int? closeLine;

  /// Everything after the opening marker, trimmed.
  final String info;

  /// The code, without the indentation or quote marks of the fence's place.
  final List<String> body = [];

  final String _marker;
  final _Container _container;

  /// The language in lower case, or an empty string when the fence names none.
  late final String language = _languagePattern
      .firstMatch(info)!
      .group(0)!
      .toLowerCase();

  bool get isDart => language == 'dart';

  /// The words after the language.
  List<String> get _words => info
      .substring(language.length)
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();

  bool get hasExample => _words.contains('@example');

  /// The one word after `@example`, or null when it is missing or not alone.
  String? get example {
    final words = _words;
    return words.length == 2 && words.first == '@example' ? words.last : null;
  }

  /// Whether [line], written into this fence, would close it.
  bool closedBy(String line) => _closes(line, _marker);
}

/// One `<!-- sample: … -->` or `<!-- samples: … -->` comment.
final class Note {
  Note._(this.line, {required this.wholeDocument, this.word, this.reason});

  final int line;

  /// True for `samples:`, which speaks for the document.
  final bool wholeDocument;

  /// `shown` or `layout free`, or null when the comment says anything else.
  final String? word;

  /// The text after the comma, or an empty string.
  final String? reason;
}

/// A Markdown document, split into lines and read once.
final class MarkdownDocument {
  MarkdownDocument(this.path, String text) : _lines = text.split('\n') {
    _read();
  }

  final String path;
  final List<String> _lines;
  final List<Fence> fences = [];
  final List<Note> notes = [];

  void _read() {
    Fence? fence;
    _Container? comment;
    for (var i = 0; i < _lines.length; i++) {
      final line = _withoutReturn(_lines[i]);
      if (fence != null) {
        final code = fence._container.strip(line);
        if (code != null) {
          if (fence.closedBy(code)) {
            fence.closeLine = i + 1;
            fence = null;
          } else {
            fence.body.add(code);
          }
          continue;
        }
        fence = null;
      }
      if (comment != null) {
        if (comment.strip(line) != null) {
          if (line.contains('-->')) comment = null;
          continue;
        }
        comment = null;
      }
      final (container, rest) = _Container.of(line);
      if (rest.startsWith('<!--')) {
        _readNote(i + 1, rest);
        if (!rest.contains('-->')) comment = container;
        continue;
      }
      final open = _openPattern.firstMatch(rest);
      if (open == null) continue;
      fence = Fence._(
        i + 1,
        (open.group(2) ?? open.group(4)!).trim(),
        open.group(1) ?? open.group(3)!,
        container,
      );
      fences.add(fence);
    }
  }

  void _readNote(int line, String comment) {
    final start = _noteStart.firstMatch(comment);
    if (start == null) return;
    final whole = _notePattern.firstMatch(comment);
    notes.add(
      Note._(
        line,
        wholeDocument: start.group(1) == 'samples',
        word: whole?.group(1),
        reason: whole?.group(2) ?? '',
      ),
    );
  }

  /// The document's text with the body of each fence in [bodies] replaced. The
  /// two fence lines and every other line stay as they are.
  String fill(Map<Fence, List<String>> bodies) =>
      [for (final edit in _edits(bodies)) ...edit.added].join('\n');

  /// A unified diff from this document to [fill] of [bodies], or an empty
  /// string when nothing changes.
  String diff(Map<Fence, List<String>> bodies) {
    // One entry per printed line: its mark, its text and its old line number.
    final marked = <(String, String)>[
      for (final edit in _edits(bodies))
        if (edit.same)
          for (final line in edit.added) (' ', line)
        else ...[
          for (final line in edit.removed) ('-', line),
          for (final line in edit.added) ('+', line),
        ],
    ];
    final near = List.filled(marked.length, false);
    for (var i = 0; i < marked.length; i++) {
      if (marked[i].$1 == ' ') continue;
      for (var j = i - _diffContext; j <= i + _diffContext; j++) {
        if (j >= 0 && j < marked.length) near[j] = true;
      }
    }
    final out = StringBuffer();
    var oldLine = 1;
    var newLine = 1;
    for (var i = 0; i < marked.length;) {
      if (!near[i]) {
        oldLine++;
        newLine++;
        i++;
        continue;
      }
      var end = i;
      while (end < marked.length && near[end]) {
        end++;
      }
      // The empty text after the last newline is no line of the file.
      final hunk = [
        for (var j = i; j < end; j++)
          if (j < marked.length - 1 || marked[j].$2.isNotEmpty) marked[j],
      ];
      final oldCount = hunk.where((line) => line.$1 != '+').length;
      final newCount = hunk.where((line) => line.$1 != '-').length;
      if (out.isEmpty) out.write('--- a/$path\n+++ b/$path\n');
      out.write('@@ -$oldLine,$oldCount +$newLine,$newCount @@\n');
      for (final (mark, text) in hunk) {
        out.write('$mark$text\n');
      }
      if (end == marked.length && marked.last.$2.isNotEmpty) {
        out.write('\\ No newline at end of file\n');
      }
      oldLine += oldCount;
      newLine += newCount;
      i = end;
    }
    return out.toString();
  }

  /// The document as runs of lines that stay and runs that are replaced, with
  /// the lines two versions of a body share at their ends kept.
  List<_Edit> _edits(Map<Fence, List<String>> bodies) {
    final edits = <_Edit>[];
    var at = 0;
    for (final fence in fences) {
      final body = bodies[fence];
      final close = fence.closeLine;
      if (body == null || close == null) continue;
      final end = _lines[fence.openLine - 1].endsWith('\r') ? '\r' : '';
      final old = _lines.sublist(fence.openLine, close - 1);
      // A line whose code is unchanged keeps its bytes, trailing marks and all.
      final fresh = [
        for (var i = 0; i < body.length; i++)
          if (i < fence.body.length && fence.body[i] == body[i])
            old[i]
          else
            '${fence._container.place(body[i])}$end',
      ];
      var head = 0;
      while (head < old.length &&
          head < fresh.length &&
          old[head] == fresh[head]) {
        head++;
      }
      var tail = 0;
      while (tail < old.length - head &&
          tail < fresh.length - head &&
          old[old.length - 1 - tail] == fresh[fresh.length - 1 - tail]) {
        tail++;
      }
      edits
        ..add(_Edit.same(_lines.sublist(at, fence.openLine + head)))
        ..add(
          _Edit(
            old.sublist(head, old.length - tail),
            fresh.sublist(head, fresh.length - tail),
          ),
        );
      at = close - 1 - tail;
    }
    return edits..add(_Edit.same(_lines.sublist(at)));
  }
}

const int _diffContext = 3;

final RegExp _languagePattern = RegExp('^[A-Za-z0-9_+#.-]*');
final RegExp _openPattern = RegExp(r'^(`{3,})([^`]*)$|^(~{3,})(.*)$');
final RegExp _noteStart = RegExp(r'^<!--\s*(samples?):');
final RegExp _notePattern = RegExp(
  r'^<!--\s*samples?:\s*(shown|layout free)\s*(?:,\s*(.*?)\s*)?-->\s*$',
);

bool _closes(String line, String marker) {
  final text = line.trimRight();
  final code = text.trimLeft();
  return text.length - code.length <= 3 &&
      code.length >= marker.length &&
      code.split('').every((char) => char == marker[0]);
}

String _withoutReturn(String line) =>
    line.endsWith('\r') ? line.substring(0, line.length - 1) : line;

final class _Edit {
  const _Edit(this.removed, this.added) : same = false;
  const _Edit.same(this.added) : removed = const [], same = true;

  final List<String> removed;
  final List<String> added;
  final bool same;
}

/// Where a fence or a comment stands: the quote marks, list markers and
/// indentation before it.
final class _Container {
  const _Container(this._prefix, this._quotes, this._indent, this._required);

  /// Splits [line] into its container and what stands in it.
  static (_Container, String) of(String line) {
    var at = 0;
    var quotes = 0;
    var afterQuote = 0;
    var afterMarker = -1;
    while (true) {
      final rest = line.substring(at);
      final quote = _quote.firstMatch(rest);
      final item = _item.firstMatch(rest);
      if (quote != null) {
        quotes++;
        at += quote.end;
        afterQuote = at;
        afterMarker = -1;
      } else if (item != null) {
        at += item.end;
        afterMarker = at;
      } else {
        break;
      }
    }
    final rest = line.substring(at).trimLeft();
    final prefix = line.substring(0, line.length - rest.length);
    return (
      _Container(
        prefix.replaceAll(RegExp(r'[^\s>]'), ' '),
        quotes,
        prefix.length - afterQuote,
        afterMarker < 0 ? 0 : afterMarker - afterQuote,
      ),
      rest,
    );
  }

  static final RegExp _quote = RegExp(r'^\s*> ?');
  static final RegExp _item = RegExp(r'^\s*(?:[-*+]|\d{1,9}[.)])\s+');

  final String _prefix;
  final int _quotes;

  /// How much indentation the code loses.
  final int _indent;

  /// The indentation a line needs to stay in a list item that starts on the
  /// container's own line.
  final int _required;

  /// [line] without this container's prefix, or null when the line is outside
  /// the container, which ends whatever stood in it.
  String? strip(String line) {
    var rest = line;
    for (var i = 0; i < _quotes; i++) {
      final quote = _quote.firstMatch(rest);
      if (quote == null) return null;
      rest = rest.substring(quote.end);
    }
    var indent = 0;
    while (indent < _indent &&
        indent < rest.length &&
        (rest[indent] == ' ' || rest[indent] == '\t')) {
      indent++;
    }
    if (indent < _required && rest.trim().isNotEmpty) return null;
    return rest.substring(indent);
  }

  /// [code] with this container's prefix; an empty line gets no trailing space.
  String place(String code) =>
      code.isEmpty ? _prefix.trimRight() : '$_prefix$code';
}
