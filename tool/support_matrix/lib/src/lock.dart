/// Resolves the model's named ranges to the numbers a maker publishes, and
/// reads and writes the lock file that keeps them.
library;

import 'dart:convert';

import 'types.dart';

/// What a maker's table says about one range.
class RangeFacts {
  /// Creates the facts of a range.
  const RangeFacts({
    required this.phrase,
    required this.arch,
    this.floor,
    this.newest,
    this.features,
    this.released,
  });

  /// The floor of a browser's range to the day it was released, `YYYY-MM-DD`, or empty
  /// when the compat data has no date for it; null for any other range.
  final Map<String, String>? released;

  /// The table's words for the versions, links replaced by their text.
  final String phrase;

  /// The architectures, links replaced by their text.
  final String arch;

  /// The floor, when the phrase names one.
  final String? floor;

  /// The newest supported version, when the phrase names one.
  final String? newest;

  /// Each compat key of the range's `needs_features` to the first version of
  /// its browser that has it, or `never`; null when the range needs none.
  final Map<String, String>? features;

  /// The same facts with the architectures [arch].
  RangeFacts withArch(String arch) => RangeFacts(
        phrase: phrase,
        arch: arch,
        floor: floor,
        newest: newest,
        features: features,
        released: released,
      );

  /// The same facts with the features [features].
  RangeFacts withFeatures(Map<String, String> features) => RangeFacts(
        phrase: phrase,
        arch: arch,
        floor: floor,
        newest: newest,
        features: features,
        released: released,
      );

  /// The same facts with the release dates [released].
  RangeFacts withReleased(Map<String, String> released) => RangeFacts(
        phrase: phrase,
        arch: arch,
        floor: floor,
        newest: newest,
        features: features,
        released: released,
      );

  /// The facts as the lock file holds them.
  Map<String, Object?> toJson() => <String, Object?>{
        'phrase': phrase,
        'arch': arch,
        if (floor != null) 'floor': floor,
        if (newest != null) 'newest': newest,
        if (features != null) 'features': features,
        if (released != null) 'released': released,
      };
}

/// One scanned call and what the data says about it.
class LockCall {
  /// Creates a call entry.
  const LockCall(this.call, {this.key, this.note, this.since, this.partial, this.on});

  /// The systems the files that make a native call run on, when the model narrows
  /// them (`seams.runs_on`); null when every tracked system counts.
  final Set<String>? on;

  /// The scanner's line, such as `web member LockManager.request`.
  final String call;

  /// The data key the call's versions were read at, when it has one.
  final String? key;

  /// Why the call has no key of its own, or takes another's versions.
  final String? note;

  /// Tracked id to the first version that has the call: a dotted number,
  /// `?` when the data says only that it exists, or `never`.
  final Map<String, String>? since;

  /// The tracked ids, in [since] order, whose statement is a partial
  /// implementation; null when none is.
  final List<String>? partial;

  /// The entry as the lock file holds it.
  Map<String, Object?> toJson() => <String, Object?>{
        'call': call,
        if (key != null) 'key': key,
        if (note != null) 'note': note,
        if (since != null) 'since': since,
        if (partial != null) 'partial': partial,
        if (on != null) 'on': (on!.toList()..sort()),
      };
}

/// The engine a browser release runs, as the compat data says it.
class EngineRelease {
  /// Creates an engine release.
  const EngineRelease(this.engine, this.version);

  /// The engine's name, such as `Blink`.
  final String engine;

  /// The engine's version, a dotted number.
  final String version;
}

/// The lock file: the cards it was read from and the ranges they yield.
class Lock {
  /// Creates a lock.
  const Lock(
    this.flutterRef,
    this.cards,
    this.ranges, {
    this.sources,
    this.calls,
    this.engines,
  });

  /// Tracked browser id to each of its release versions and the engine that
  /// release runs; null for a lock that holds none.
  final Map<String, Map<String, EngineRelease>>? engines;

  /// The data files' versions, such as `bcd` to the compat data's version;
  /// null for a lock that holds no scanned calls.
  final Map<String, String>? sources;

  /// The scanned calls in the scanner's order; null for a lock that holds
  /// none.
  final List<LockCall>? calls;

  /// The commit of Flutter's documentation the cards come from.
  final String flutterRef;

  /// Card name to its attributes.
  final Map<String, Map<String, String>> cards;

  /// Range name to its facts, in model order.
  final Map<String, RangeFacts> ranges;
}

/// A reason the lock cannot be built from the model and the cards.
class LockProblem implements Exception {
  /// Creates a lock problem.
  const LockProblem(this.problem);

  /// The finding, with its kind: `unknown-card` or `bad-phrase`.
  final Problem problem;

  @override
  String toString() => '${problem.kind}: ${problem.message}';
}

final RegExp _card = RegExp(r'<PlatformCard\b((?:"[^"]*"|[^">])*)/>');
final RegExp _attribute = RegExp(r'([A-Za-z][A-Za-z-]*)="([^"]*)"');
final RegExp _link = RegExp(r'\[([^\]]*)\]\([^)]*\)');
final RegExp _latest = RegExp(r'^Latest \d+$');
final RegExp _andNewer = RegExp(r'^(.+) and newer$');
final RegExp _toRange = RegExp(r'^(.+?) to (.+)$');
final RegExp _bracketed = RegExp(r'\((\d+(?:\.\d+)*)\)');
final RegExp _dotted = RegExp(r'\d+(?:\.\d+)*');

const List<String> _keptAttributes = <String>['arch', 'supported'];

/// Every `<PlatformCard ... />` of [markdown] by its `name`, in order, with
/// the attributes `arch` and `supported`.
Map<String, Map<String, String>> parseCards(String markdown) {
  final Map<String, Map<String, String>> cards = <String, Map<String, String>>{};
  for (final RegExpMatch card in _card.allMatches(markdown)) {
    final Map<String, String> attributes = <String, String>{
      for (final RegExpMatch a in _attribute.allMatches(card.group(1)!))
        a.group(1)!: a.group(2)!,
    };
    final String? name = attributes['name'];
    if (name == null) {
      continue;
    }
    cards[name] = <String, String>{
      for (final String key in _keptAttributes)
        if (attributes.containsKey(key)) key: attributes[key]!,
    };
  }
  return cards;
}

/// [text] with each `[words](address)` replaced by `words`.
String withoutLinks(String text) =>
    text.replaceAllMapped(_link, (Match m) => m.group(1)!);

/// Reads a table phrase such as `24 to 37`, `15.6 and newer` or `15, 26, 27`;
/// the facts have an empty `arch`.
///
/// Throws a [FormatException] when a part names no number, or the phrase is
/// `Latest N`, which names no floor.
RangeFacts parsePhrase(String phrase) {
  final String text = withoutLinks(phrase).trim();
  if (_latest.hasMatch(text)) {
    throw FormatException(
        '"$text": names no floor; give the range no card, only tracks, and its calls decide the floor');
  }
  final RegExpMatch? andNewer = _andNewer.firstMatch(text);
  if (andNewer != null) {
    return RangeFacts(
        phrase: text, arch: '', floor: _number(andNewer.group(1)!, text));
  }
  final RegExpMatch? toRange = _toRange.firstMatch(text);
  if (toRange != null) {
    return RangeFacts(
      phrase: text,
      arch: '',
      floor: _number(toRange.group(1)!, text),
      newest: _number(toRange.group(2)!, text),
    );
  }
  final List<String> parts = text.split(',');
  return RangeFacts(
    phrase: text,
    arch: '',
    floor: _number(parts.first, text),
    newest: _number(parts.last, text),
  );
}

String _number(String part, String phrase) {
  final RegExpMatch? bracketed = _bracketed.firstMatch(part);
  if (bracketed != null) {
    return bracketed.group(1)!;
  }
  final RegExpMatch? plain = _dotted.firstMatch(part);
  if (plain == null) {
    throw FormatException('"$phrase": the part "${part.trim()}" has no number');
  }
  return plain.group(0)!;
}

/// Builds the lock for [model]'s ranges from [cards] of the Flutter commit
/// [ref].
///
/// Throws a [LockProblem] for a card the file lacks (`unknown-card`) or a
/// phrase with no number (`bad-phrase`).
Lock buildLock(Model model, Map<String, Map<String, String>> cards, String ref) {
  final Map<String, RangeFacts> ranges = <String, RangeFacts>{};
  for (final MapEntry<String, RangeSource> entry in model.ranges.entries) {
    final RangeSource source = entry.value;
    if (source.computed) {
      ranges[entry.key] = RangeFacts(phrase: '', arch: source.arch ?? '');
      continue;
    }
    final String phrase;
    final String arch;
    final String? card = source.flutter;
    if (card != null) {
      final Map<String, String>? attributes = cards[card];
      if (attributes == null) {
        throw LockProblem(Problem('unknown-card',
            'ranges.${entry.key}: Flutter\'s file has no card "$card"'));
      }
      phrase = attributes['supported'] ?? '';
      arch = attributes['arch'] ?? '';
    } else {
      phrase = source.stated ?? '';
      arch = source.arch ?? '';
    }
    try {
      ranges[entry.key] = parsePhrase(phrase).withArch(withoutLinks(arch).trim());
    } on FormatException catch (error) {
      throw LockProblem(
          Problem('bad-phrase', 'ranges.${entry.key}: ${error.message}'));
    }
  }
  return Lock(ref, cards, ranges);
}

/// The lock as the text of its file: two-space indent, a final newline.
String encodeLock(Lock lock) {
  final Map<String, Object?> json = <String, Object?>{
    'flutter': <String, Object?>{'ref': lock.flutterRef, 'cards': lock.cards},
    'ranges': <String, Object?>{
      for (final MapEntry<String, RangeFacts> e in lock.ranges.entries)
        e.key: e.value.toJson(),
    },
    if (lock.sources != null) 'sources': lock.sources,
    if (lock.calls != null)
      'calls': <Object?>[for (final LockCall c in lock.calls!) c.toJson()],
    if (lock.engines != null)
      'engines': <String, Object?>{
        for (final String id in lock.engines!.keys.toList()..sort())
          id: <String, Object?>{
            for (final String version
                in lock.engines![id]!.keys.toList()..sort())
              version: <String, String>{
                'engine': lock.engines![id]![version]!.engine,
                'engine_version': lock.engines![id]![version]!.version,
              },
          },
      },
  };
  return '${const JsonEncoder.withIndent('  ').convert(json)}\n';
}

/// Reads the text [json] of a lock file.
///
/// Throws a [FormatException] when it is not a lock.
Lock decodeLock(String json) {
  final Object? root = jsonDecode(json);
  final Map<String, Object?> top = _object(root, 'lock');
  final Map<String, Object?> flutter = _object(top['flutter'], 'flutter');
  final Object? ref = flutter['ref'];
  if (ref is! String) {
    throw const FormatException('flutter.ref: must be text');
  }
  final Map<String, Map<String, String>> cards = <String, Map<String, String>>{};
  for (final MapEntry<String, Object?> card
      in _object(flutter['cards'], 'flutter.cards').entries) {
    final Map<String, Object?> attributes =
        _object(card.value, 'flutter.cards.${card.key}');
    cards[card.key] = <String, String>{
      for (final MapEntry<String, Object?> a in attributes.entries)
        a.key: _text(a.value, 'flutter.cards.${card.key}.${a.key}'),
    };
  }
  final Map<String, RangeFacts> ranges = <String, RangeFacts>{};
  for (final MapEntry<String, Object?> range
      in _object(top['ranges'], 'ranges').entries) {
    final String at = 'ranges.${range.key}';
    final Map<String, Object?> facts = _object(range.value, at);
    ranges[range.key] = RangeFacts(
      phrase: _text(facts['phrase'], '$at.phrase'),
      arch: _text(facts['arch'], '$at.arch'),
      floor: facts['floor'] == null ? null : _text(facts['floor'], '$at.floor'),
      newest:
          facts['newest'] == null ? null : _text(facts['newest'], '$at.newest'),
      features: facts['features'] == null
          ? null
          : <String, String>{
              for (final MapEntry<String, Object?> f
                  in _object(facts['features'], '$at.features').entries)
                f.key: _text(f.value, '$at.features.${f.key}'),
            },
      released: facts['released'] == null
          ? null
          : <String, String>{
              for (final MapEntry<String, Object?> r
                  in _object(facts['released'], '$at.released').entries)
                r.key: _text(r.value, '$at.released.${r.key}'),
            },
    );
  }
  Map<String, String>? sources;
  if (top.containsKey('sources')) {
    sources = <String, String>{
      for (final MapEntry<String, Object?> entry
          in _object(top['sources'], 'sources').entries)
        entry.key: _text(entry.value, 'sources.${entry.key}'),
    };
  }
  List<LockCall>? calls;
  if (top.containsKey('calls')) {
    final Object? raw = top['calls'];
    if (raw is! List<dynamic>) {
      throw const FormatException('calls: must be a list');
    }
    calls = <LockCall>[];
    for (int i = 0; i < raw.length; i++) {
      final String at = 'calls[$i]';
      final Map<String, Object?> entry = _object(raw[i], at);
      Map<String, String>? since;
      if (entry.containsKey('since')) {
        since = <String, String>{
          for (final MapEntry<String, Object?> s
              in _object(entry['since'], '$at.since').entries)
            s.key: _text(s.value, '$at.since.${s.key}'),
        };
      }
      calls.add(LockCall(
        _text(entry['call'], '$at.call'),
        key: entry['key'] == null ? null : _text(entry['key'], '$at.key'),
        note: entry['note'] == null ? null : _text(entry['note'], '$at.note'),
        since: since,
        partial: entry['partial'] == null
            ? null
            : <String>[
                for (final Object? id in _list(entry['partial'], '$at.partial'))
                  _text(id, '$at.partial'),
              ],
        on: entry['on'] == null
            ? null
            : <String>{
                for (final Object? id in _list(entry['on'], '$at.on')) _text(id, '$at.on'),
              },
      ));
    }
  }
  Map<String, Map<String, EngineRelease>>? engines;
  if (top.containsKey('engines')) {
    engines = <String, Map<String, EngineRelease>>{};
    for (final MapEntry<String, Object?> browser
        in _object(top['engines'], 'engines').entries) {
      final String at = 'engines.${browser.key}';
      engines[browser.key] = <String, EngineRelease>{
        for (final MapEntry<String, Object?> release
            in _object(browser.value, at).entries)
          release.key: _engineRelease(release.value, '$at.${release.key}'),
      };
    }
  }
  return Lock(ref, cards, ranges,
      sources: sources, calls: calls, engines: engines);
}

EngineRelease _engineRelease(Object? node, String path) {
  final Map<String, Object?> facts = _object(node, path);
  return EngineRelease(
    _text(facts['engine'], '$path.engine'),
    _text(facts['engine_version'], '$path.engine_version'),
  );
}

Map<String, Object?> _object(Object? node, String path) {
  if (node is! Map<String, dynamic>) {
    throw FormatException('$path: must be an object');
  }
  return node;
}

List<Object?> _list(Object? node, String path) {
  if (node is! List<dynamic>) {
    throw FormatException('$path: must be a list');
  }
  return node;
}

String _text(Object? node, String path) {
  if (node is! String) {
    throw FormatException('$path: must be text');
  }
  return node;
}

/// Compares dotted numbers part by part; a missing part counts as 0.
int compareVersions(String a, String b) {
  final List<int> left = a.split('.').map(int.parse).toList();
  final List<int> right = b.split('.').map(int.parse).toList();
  final int length = left.length > right.length ? left.length : right.length;
  for (int i = 0; i < length; i++) {
    final int x = i < left.length ? left[i] : 0;
    final int y = i < right.length ? right[i] : 0;
    if (x != y) {
      return x < y ? -1 : 1;
    }
  }
  return 0;
}

/// The name of the range [factor] resolves in for a cell, or null when the
/// factor has none. [valueOf] gives the cell's value for a factor name.
String? rangeNameFor(Factor factor, String Function(String factor) valueOf) =>
    _chosenName(factor.range, valueOf);

/// The name of the card [factor]'s `listed` names for a cell, or null when
/// the cell's value of the `by` factor names no card. [valueOf] is as in
/// [rangeNameFor].
String? cardNameFor(Factor factor, String Function(String factor) valueOf) =>
    _chosenName(factor.listed, valueOf);

String? _chosenName(FactorRange? range, String Function(String factor) valueOf) {
  if (range == null) {
    return null;
  }
  final String? by = range.by;
  return by == null ? range.name : range.of[valueOf(by)];
}

final RegExp _parenthesis = RegExp(r'\([^)]*\)');

/// The architectures a card's `arch` text lists, each lower-cased, with its
/// parenthesised notes dropped: `x64, Arm64 (beta)` is `x64` and `arm64`.
List<String> cardWords(String arch) => <String>[
      for (final String part in arch.replaceAll(_parenthesis, '').split(','))
        if (part.trim().isNotEmpty) part.trim().toLowerCase(),
    ];

/// The cards the model's factors name in `listed`, each once, in model order.
List<String> listedCards(Model model) {
  final List<String> cards = <String>[];
  for (final World world in model.worlds) {
    for (final Factor factor in world.factors) {
      final FactorRange? listed = factor.listed;
      if (listed == null) {
        continue;
      }
      for (final String card in listed.of.values) {
        if (!cards.contains(card)) {
          cards.add(card);
        }
      }
    }
  }
  return cards;
}

/// A `stale-lock` problem for each card a `listed` names that [lock] lacks:
/// a lock read before the card was added cannot check the values it lists.
/// [lockPath] is the lock file the lock was read from, named in each problem.
List<Problem> listedLockProblems(Model model, Lock lock, String lockPath) => <Problem>[
      for (final String card in listedCards(model))
        if (!lock.ranges.containsKey(card))
          Problem('stale-lock',
              '$lockPath: the lock has no range "$card", which a listed factor names; run lock'),
    ];

final RegExp _template = RegExp(r'\{(floor|newest)\}');

/// [text] with `{floor}` replaced by [floor] and `{newest}` by the newest
/// number of [facts], or null when a template needs a number that is missing.
///
/// [floor] is the range's one floor, which `effectiveFloor` gives.
String? fillTemplates(String text, RangeFacts? facts, String? floor) {
  if (missingNumber(text, facts, floor) != null) {
    return null;
  }
  return text.replaceAllMapped(_template,
      (Match m) => m.group(1) == 'floor' ? floor! : facts!.newest!);
}

/// `floor` or `newest` for the first template of [text] whose number is
/// missing, or null when none is. [floor] is as in [fillTemplates].
String? missingNumber(String text, RangeFacts? facts, String? floor) {
  for (final RegExpMatch match in _template.allMatches(text)) {
    final String kind = match.group(1)!;
    if ((kind == 'floor' ? floor : facts?.newest) == null) {
      return kind;
    }
  }
  return null;
}
