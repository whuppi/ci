/// Resolves the calls a scanner found to the first versions that have them,
/// and judges them against the floors of the model's ranges.
library;

import 'package:yaml/yaml.dart';

import 'lock.dart';
import 'types.dart';

/// The data kind of the scanner's web lines.
const String bcdKind = 'bcd';

/// The data kind of the scanner's native lines.
const String nativeKind = 'native';

final RegExp _number = RegExp(r'^\d+(\.\d+)*$');

/// A page that a branch or a default branch names: its text changes with the next commit.
final RegExp _movingPage = RegExp(r'refs/heads/|/main/|/master/');

/// The ids the model's ranges track for [kind] (`bcd` or `native`), in range
/// order, each once.
List<String> trackedIds(Model model, String kind) {
  final List<String> ids = <String>[];
  for (final RangeSource source in model.ranges.values) {
    final String? tracks = source.tracks;
    if (tracks != null && tracks.startsWith('$kind/')) {
      final String id = tracks.substring(kind.length + 1);
      if (!ids.contains(id)) {
        ids.add(id);
      }
    }
  }
  return ids;
}

/// The browser ids whose releases the lock's engines hold: those tracked by a
/// range that has `engine_of` or is named by one, in range order, each once.
List<String> engineIds(Model model) {
  final Set<String> named = <String>{
    for (final RangeSource source in model.ranges.values)
      if (source.engineOf != null) source.engineOf!,
  };
  final List<String> ids = <String>[];
  for (final MapEntry<String, RangeSource> entry in model.ranges.entries) {
    final (String, String)? track = trackOf(entry.value);
    if (track == null ||
        track.$1 != bcdKind ||
        (entry.value.engineOf == null && !named.contains(entry.key)) ||
        ids.contains(track.$2)) {
      continue;
    }
    ids.add(track.$2);
  }
  return ids;
}

/// The engines of every release of the browsers [ids] in the compat data
/// [bcd]: release version to its engine and engine version, for the releases
/// that have both.
///
/// Throws a [FormatException] when the data has no such browser.
Map<String, Map<String, EngineRelease>> engineReleases(
  Object? bcd,
  List<String> ids,
) {
  final Object? browsers = bcd is Map<String, dynamic> ? bcd['browsers'] : null;
  final Map<String, Map<String, EngineRelease>> out =
      <String, Map<String, EngineRelease>>{};
  for (final String id in ids) {
    final Object? browser = browsers is Map<String, dynamic> ? browsers[id] : null;
    final Object? releases =
        browser is Map<String, dynamic> ? browser['releases'] : null;
    if (releases is! Map<String, dynamic>) {
      throw FormatException('the compat data has no releases of the browser "$id"');
    }
    final Map<String, EngineRelease> held = <String, EngineRelease>{};
    for (final MapEntry<String, dynamic> release in releases.entries) {
      final Object? facts = release.value;
      if (facts is! Map<String, dynamic>) {
        continue;
      }
      final Object? engine = facts['engine'];
      final Object? version = facts['engine_version'];
      if (engine is String && version is String && _number.hasMatch(version)) {
        held[release.key] = EngineRelease(engine, version);
      }
    }
    out[id] = <String, EngineRelease>{
      for (final String version in held.keys.toList()..sort())
        version: held[version]!,
    };
  }
  return out;
}

/// The release of [id] at [floor] in the lock's engines, found by the exact
/// version or by the same number with a trailing `.0` added or removed; null
/// when the lock has none.
EngineRelease? engineReleaseAt(Lock lock, String id, String floor) {
  final Map<String, EngineRelease>? releases = lock.engines?[id];
  if (releases == null) {
    return null;
  }
  final String other =
      floor.endsWith('.0') ? floor.substring(0, floor.length - 2) : '$floor.0';
  return releases[floor] ?? releases[other];
}

/// The engine of [range]'s release at its floor and the engine of the named
/// range's release at its floor, for a range with `engine_of` whose floors
/// and releases are known; else null.
(EngineRelease, EngineRelease)? engineArgument(
  Model model,
  Lock? lock,
  String range,
) {
  final RangeSource? source = model.ranges[range];
  final String? named = source?.engineOf;
  if (lock == null || source == null || named == null) {
    return null;
  }
  final String? floor = effectiveFloor(model, lock, range);
  final String? namedFloor = effectiveFloor(model, lock, named);
  final (String, String)? track = trackOf(source);
  final (String, String)? namedTrack = trackOf(model.ranges[named]!);
  if (floor == null || namedFloor == null || track == null || namedTrack == null) {
    return null;
  }
  final EngineRelease? own = engineReleaseAt(lock, track.$2, floor);
  final EngineRelease? theirs = engineReleaseAt(lock, namedTrack.$2, namedFloor);
  return own == null || theirs == null ? null : (own, theirs);
}

/// [lock] with the release date of the floor of each range that tracks a browser, read
/// from the compat data [bcd]: empty when the data has none, since its schema asks for
/// no date. A release is found with a trailing `.0` added or removed, as
/// [engineReleaseAt] finds one.
Lock withReleaseDates(Model model, Lock lock, Object? bcd) {
  final Object? browsers = bcd is Map<String, dynamic> ? bcd['browsers'] : null;
  String dateOf(String id, String floor) {
    final Object? browser = browsers is Map<String, dynamic> ? browsers[id] : null;
    final Object? releases = browser is Map<String, dynamic> ? browser['releases'] : null;
    if (releases is! Map<String, dynamic>) {
      return '';
    }
    final String other =
        floor.endsWith('.0') ? floor.substring(0, floor.length - 2) : '$floor.0';
    final Object? release = releases[floor] ?? releases[other];
    final Object? date = release is Map<String, dynamic> ? release['release_date'] : null;
    return date is String ? date : '';
  }

  final Map<String, RangeFacts> ranges = <String, RangeFacts>{...lock.ranges};
  for (final MapEntry<String, RangeSource> entry in model.ranges.entries) {
    final (String, String)? track = trackOf(entry.value);
    final String? floor = effectiveFloor(model, lock, entry.key);
    final RangeFacts? facts = ranges[entry.key];
    if (track != null && track.$1 == bcdKind && floor != null && facts != null) {
      ranges[entry.key] =
          facts.withReleased(<String, String>{floor: dateOf(track.$2, floor)});
    }
  }
  return Lock(lock.flutterRef, lock.cards, ranges,
      sources: lock.sources, calls: lock.calls, engines: lock.engines);
}

/// The `__meta.version` of a compat data file, or null when it has none.
String? bcdVersion(Object? bcd) {
  if (bcd is Map<String, dynamic>) {
    final Object? meta = bcd['__meta'];
    if (meta is Map<String, dynamic> && meta['version'] is String) {
      return meta['version'] as String;
    }
  }
  return null;
}

/// Reads the table of native symbols: symbol to the first version of each
/// system that has it. A typed value for a system in [computed] is refused: its
/// number is computed from the vendor's file.
///
/// Every entry has `since` (system id to a dotted number written as text) and
/// `source`: for each system of `since`, and no other, a map with a `page` and
/// a `quote`, both non-empty text, and an optional `note`.
///
/// Throws a [FormatException] whose message starts with `symbols.<name>` when
/// the table is not that shape.
Map<String, Map<String, String>> parseSymbols(
  String yamlText, {
  Set<String> computed = const <String>{},
}) {
  final Object? root;
  try {
    root = loadYaml(yamlText);
  } on YamlException catch (error) {
    throw FormatException('symbols: ${error.message}');
  }
  if (root == null) {
    return <String, Map<String, String>>{};
  }
  if (root is! YamlMap) {
    throw const FormatException('symbols: must be a map');
  }
  final Map<String, Map<String, String>> out = <String, Map<String, String>>{};
  for (final MapEntry<dynamic, dynamic> entry in root.entries) {
    final String at = 'symbols.${entry.key}';
    final Object? value = entry.value;
    if (value is! YamlMap) {
      throw FormatException('$at: must be a map');
    }
    for (final dynamic key in value.keys) {
      if (key != 'since' && key != 'source') {
        throw FormatException('$at: unknown key $key');
      }
    }
    if (value['since'] is! YamlMap) {
      throw FormatException('$at.since: must be a map');
    }
    final YamlMap since = value['since'] as YamlMap;
    final Map<String, String> versions = <String, String>{};
    for (final MapEntry<dynamic, dynamic> s in since.entries) {
      if (computed.contains('${s.key}')) {
        throw FormatException(
            '$at.since.${s.key}: a computed system, its number comes from the vendor file, not the table');
      }
      final Object? version = s.value;
      if (version is! String || !_number.hasMatch(version)) {
        throw FormatException(
            '$at.since.${s.key}: must be a dotted number written as text');
      }
      versions['${s.key}'] = version;
    }
    final Object? source = value['source'];
    if (source is! YamlMap) {
      throw FormatException('$at.source: must be a map with a page and a quote for each system of since');
    }
    for (final dynamic id in source.keys) {
      if (!versions.containsKey('$id')) {
        throw FormatException('$at.source.$id: has no matching entry in since');
      }
    }
    for (final String id in versions.keys) {
      final Object? verdict = source[id];
      final String where = '$at.source.$id';
      if (verdict is! YamlMap) {
        throw FormatException('$where: must be a map with a page and a quote');
      }
      for (final dynamic key in verdict.keys) {
        if (key != 'page' && key != 'quote' && key != 'note') {
          throw FormatException('$where: unknown key $key');
        }
      }
      for (final String part in const <String>['page', 'quote']) {
        final Object? text = verdict[part];
        if (text is! String || text.trim().isEmpty) {
          throw FormatException('$where.$part: must be non-empty text');
        }
      }
      if (_movingPage.hasMatch('${verdict['page']}')) {
        throw FormatException(
            '$where.page: a branch moves, so the page must be a commit id, a release tag or an SDK version');
      }
      if (verdict.containsKey('note') && verdict['note'] is! String) {
        throw FormatException('$where.note: must be text');
      }
    }
    out['${entry.key}'] = versions;
  }
  return out;
}

Map<String, dynamic>? _node(Object? bcd, String key) {
  Object? at = bcd;
  for (final String part in key.split('.')) {
    if (at is! Map<String, dynamic>) {
      return null;
    }
    at = at[part];
  }
  return at is Map<String, dynamic> ? at : null;
}

bool _hasData(Object? bcd, String key) =>
    _node(bcd, key)?.containsKey('__compat') ?? false;

String _version(Object? added) {
  if (added is String) {
    return added.startsWith('≤') ? added.substring(1) : added;
  }
  return added == true ? '?' : 'never';
}

/// The statement of the browser [id] that counts at [node]: the first one
/// without `flags`, `prefix` or `alternative_name`, or null when none counts.
Map<String, dynamic>? _statement(Map<String, dynamic> node, String id) {
  final Object? compat = node['__compat'];
  final Object? support = compat is Map<String, dynamic> ? compat['support'] : null;
  final Object? entry = support is Map<String, dynamic> ? support[id] : null;
  final List<Object?> statements = entry is List<dynamic> ? entry : <Object?>[?entry];
  for (final Object? statement in statements) {
    if (statement is Map<String, dynamic> &&
        !statement.containsKey('flags') &&
        !statement.containsKey('prefix') &&
        !statement.containsKey('alternative_name')) {
      return statement;
    }
  }
  return null;
}

/// What resolving the scanner's lines yields.
class Resolved {
  /// Creates a result.
  const Resolved(this.calls, this.problems);

  /// One entry per line, in order.
  final List<LockCall> calls;

  /// The lines that could not be resolved.
  final List<Problem> problems;
}

const String _optionsNote = 'an options object, no data of its own';
const String _plainMemberNote = 'a member of an object with no data of its own';

/// Resolves each of the scanner's [lines] against the compat data [bcd] (the
/// decoded JSON file) and the table of [symbols].
///
/// The problems are `unmapped-name`, `unknown-symbol`, `no-data` and
/// `unreadable-call`; a line with a problem has no entry. [tablePath] names the
/// file a missing row belongs in.
Resolved resolveCalls(
  List<String> lines,
  Model model,
  Object? bcd,
  Map<String, Map<String, String>> symbols, {
  String tablePath = 'native_symbols.yaml',
  Map<String, Set<String>>? onBySymbol,
  Set<String> computed = const <String>{},
}) {
  final List<String> browsers = trackedIds(model, bcdKind);
  final List<String> systems = trackedIds(model, nativeKind);
  final List<LockCall> calls = <LockCall>[];
  final List<Problem> problems = <Problem>[];

  void data(String line, String key, {String? note}) {
    if (_hasData(bcd, key)) {
      Map<String, String>? since;
      List<String>? partial;
      if (browsers.isNotEmpty) {
        final Map<String, dynamic> node = _node(bcd, key)!;
        since = <String, String>{};
        final List<String> inPart = <String>[];
        for (final String id in browsers) {
          final Map<String, dynamic>? statement = _statement(node, id);
          since[id] = statement == null ? 'never' : _version(statement['version_added']);
          if (statement?['partial_implementation'] == true) {
            inPart.add(id);
          }
        }
        partial = inPart.isEmpty ? null : inPart;
      }
      calls.add(LockCall(line, key: key, note: note, since: since, partial: partial));
    } else {
      problems.add(Problem('no-data', '$line: the data has no $key'));
    }
  }

  void options(String line) => calls.add(LockCall(line, note: _optionsNote));

  // The data describes interfaces. A plain object a call takes or returns (a
  // dictionary in the browsers' interface language) has no entry, so neither
  // has a member of it: the call that takes or returns it carries the version.
  void plainMember(String line) => calls.add(LockCall(line, note: _plainMemberNote));

  for (final String line in lines) {
    final List<String> parts = line.split(' ');
    final String kind = parts.length > 1 ? parts[1] : '';
    final String rest = parts.skip(2).join(' ');
    if (parts.first == 'native') {
      if (rest == '?') {
        problems.add(Problem('unreadable-call', '$line: the symbol is not a string literal'));
        continue;
      }
      final Map<String, String>? row = symbols[rest];
      if (row == null) {
        problems.add(Problem('unknown-symbol', '$line: no row for it in $tablePath'));
        continue;
      }
      final Map<String, String> since = <String, String>{
        for (final String id in systems)
          if (row.containsKey(id)) id: row[id]!,
      };
      final Set<String>? on = onBySymbol?[rest];
      final LockCall call = LockCall(line, since: since.isEmpty ? null : since, on: on);
      for (final String id in systems) {
        final bool runs = on == null || on.contains(id);
        if (runs && !row.containsKey(id) && !isExcepted(model, call)) {
          problems.add(Problem('missing-system-value',
              '$line: the row in $tablePath has no $id value, so the floor of $id would not see it; '
              'give the row a $id value, or except the call'));
        }
        if (!runs && row.containsKey(id) && !computed.contains(id)) {
          problems.add(Problem('stale-system-value',
              '$line: the row in $tablePath gives $id a value, but no file that makes the call runs on $id'));
        }
      }
      calls.add(call);
      continue;
    }
    switch (kind) {
      case 'type':
        if (_node(bcd, 'api.$rest') == null) {
          options(line);
        } else {
          data(line, 'api.$rest');
        }
      case 'construct':
        if (_node(bcd, 'api.$rest') == null) {
          options(line);
        } else {
          data(line, 'api.$rest.$rest');
        }
      case 'static':
        final List<String> at = rest.split('.');
        data(line, 'api.${at.first}.${at.last}_static');
      case 'setter':
        final List<String> at = rest.split('.');
        final String name = at.last;
        final String member =
            name.startsWith('on') && name.length > 2 ? '${name.substring(2)}_event' : name;
        if (_node(bcd, 'api.${at.first}') == null) {
          plainMember(line);
        } else {
          data(line, 'api.${at.first}.$member');
        }
      case 'member':
        final List<String> at = rest.split('.');
        final String name = at.last.endsWith('_')
            ? at.last.substring(0, at.last.length - 1)
            : at.last;
        if (_node(bcd, 'api.${at.first}') == null) {
          plainMember(line);
        } else {
          data(line, 'api.${at.first}.$name');
        }
      case 'argument':
        final String parameter = parts[2].split('.').last;
        final String via = parts[3];
        if (via == '-') {
          options(line);
        } else if (_hasData(bcd, 'api.$via.options_${parameter}_parameter')) {
          data(line, 'api.$via.options_${parameter}_parameter');
        } else {
          data(line, 'api.$via', note: 'no data of its own; takes the version of $via');
        }
      case 'need':
        final ExtraCall? need = model.extraCalls.where((ExtraCall n) => n.key == rest).firstOrNull;
        if (need == null) {
          problems.add(Problem('unreadable-call', '$line: the model has no such need'));
        } else {
          data(line, need.key, note: need.why);
        }
      case 'name':
        if (rest == '?') {
          problems.add(Problem('unreadable-call', '$line: the name is not a string literal'));
        } else {
          final String? mapped = model.names[rest];
          if (mapped == null) {
            problems.add(Problem('unmapped-name', '$line: `names` does not say what "$rest" is'));
          } else if (mapped == 'builtin') {
            calls.add(LockCall(line, note: 'a name of the language'));
          } else {
            data(line, 'api.$mapped');
          }
        }
      default:
        problems.add(Problem('unreadable-call', '$line: not a line the scanner writes'));
    }
  }
  return Resolved(calls, problems);
}

/// The rows of [symbols] that no native line of [lines] uses: `stale-symbol`.
List<Problem> staleSymbols(List<String> lines, Map<String, Map<String, String>> symbols) {
  final Set<String> used = <String>{
    for (final String line in lines)
      if (line.startsWith('native ')) line.split(' ').skip(2).join(' '),
  };
  return <Problem>[
    for (final String name in symbols.keys)
      if (!used.contains(name))
        Problem('stale-symbol', 'symbols.$name: no scanned call uses it, delete the row'),
  ];
}

/// The `(kind, id)` a range tracks, or null when it tracks nothing.
(String, String)? trackOf(RangeSource source) {
  final String? tracks = source.tracks;
  if (tracks == null) {
    return null;
  }
  final int slash = tracks.indexOf('/');
  return (tracks.substring(0, slash), tracks.substring(slash + 1));
}

/// The floor that counts for [range]: the lock's for a range a table states,
/// and for a computed range the greater of what its calls need and the
/// model's `floor`; null when there is none. Every reader of a range's floor
/// takes it from here.
String? effectiveFloor(Model model, Lock? lock, String range) {
  if (lock == null) {
    return null;
  }
  final RangeSource? source = model.ranges[range];
  if (source == null || !source.computed) {
    return lock.ranges[range]?.floor;
  }
  final String? minimum = minimumFor(model, lock, range);
  final String? needed =
      minimum != null && _number.hasMatch(minimum) ? minimum : null;
  final String? raised = source.floor;
  if (needed == null || raised == null) {
    return needed ?? raised;
  }
  return compareVersions(raised, needed) > 0 ? raised : needed;
}

/// [text] with its templates filled from the range [rangeName], or null when
/// it needs a number the range lacks; a null [rangeName] has no numbers.
String? fillForRange(Model model, Lock? lock, String? rangeName, String text) =>
    fillTemplates(
      text,
      rangeName == null ? null : lock?.ranges[rangeName],
      rangeName == null ? null : effectiveFloor(model, lock, rangeName),
    );

/// The `no-number` problem for [text] at [where], when the range [rangeName]
/// lacks a number a template of [text] needs; else null.
Problem? noNumber(
  Model model,
  Lock? lock,
  String? rangeName,
  String text,
  String where,
) {
  final String? missing = missingNumber(
    text,
    rangeName == null ? null : lock?.ranges[rangeName],
    rangeName == null ? null : effectiveFloor(model, lock, rangeName),
  );
  return missing == null
      ? null
      : Problem('no-number',
          '$where: the range "${rangeName ?? ''}" has no $missing number');
}

/// The words of [facts] for [range] as a table says them: the phrase, or
/// `<floor> and newer` for a computed range, empty when it has no floor.
String supportedPhrase(Model model, Lock lock, String range, RangeFacts facts) {
  if (!(model.ranges[range]?.computed ?? false)) {
    return facts.phrase;
  }
  final String? floor = effectiveFloor(model, lock, range);
  return floor == null ? '' : '$floor and newer';
}

/// The data key an exception pattern is matched against: the key without its
/// `api.` start, or the whole key of a `web need` call; null for any other
/// call.
String? _exceptionKey(LockCall call) {
  const String native = 'native symbol ';
  if (call.call.startsWith(native)) {
    return 'native.${call.call.substring(native.length)}';
  }
  final String? key = call.key;
  if (key == null) {
    return null;
  }
  if (call.call.startsWith('web need ')) {
    return key;
  }
  return key.startsWith('api.') ? key.substring(4) : null;
}

/// Whether [call] is covered by an exception of the model.
/// One `exception-unrun` problem for each detected exception whose variant no
/// row runs: a row runs a variant when one of its cells has that value.
List<Problem> unrunExceptions(Model model, List<RunRow> rows) {
  final List<Problem> problems = <Problem>[];
  for (int i = 0; i < model.exceptions.length; i++) {
    final String? variant = model.exceptions[i].variant;
    if (variant == null) {
      continue;
    }
    final bool run = rows.any((RunRow row) =>
        row.cells.any((String id) => id.split('/').contains(variant)));
    if (!run) {
      problems.add(Problem('exception-unrun',
          'exceptions[$i]: no row runs the variant $variant'));
    }
  }
  return problems;
}

bool isExcepted(Model model, LockCall call) {
  final String? bare = _exceptionKey(call);
  return bare != null && model.exceptions.any((CallException e) => e.covers(bare));
}

/// The exception that covers [call], or null.
CallException? exceptionFor(Model model, LockCall call) {
  final String? bare = _exceptionKey(call);
  if (bare == null) {
    return null;
  }
  for (final CallException exception in model.exceptions) {
    if (exception.covers(bare)) {
      return exception;
    }
  }
  return null;
}

bool _ofKind(LockCall call, String kind) =>
    call.call.startsWith(kind == bcdKind ? 'web ' : 'native ');

/// The greatest first version the unexcepted calls of [range] need: a dotted
/// number, `never` when one of them is in no version, or null when no call has
/// a number for the range's id (or the range tracks nothing).
String? minimumFor(Model model, Lock lock, String range) {
  final RangeSource? source = model.ranges[range];
  final (String, String)? track = source == null ? null : trackOf(source);
  if (track == null) {
    return null;
  }
  String? greatest;
  for (final LockCall call in lock.calls ?? const <LockCall>[]) {
    final String? value = call.since?[track.$2];
    if (!_ofKind(call, track.$1) ||
        (call.on != null && !call.on!.contains(track.$2)) ||
        value == null ||
        isExcepted(model, call) ||
        (value != 'never' && !_number.hasMatch(value))) {
      continue;
    }
    if (value == 'never') {
      return 'never';
    }
    if (greatest == null || compareVersions(value, greatest) > 0) {
      greatest = value;
    }
  }
  // A feature counts toward its own range's floor only: the lock holds the
  // features of each range, and they are read here, never from the calls.
  for (final String value in lock.ranges[range]?.features?.values ?? const <String>[]) {
    if (value == 'never') {
      return 'never';
    }
    if (!_number.hasMatch(value)) {
      continue;
    }
    if (greatest == null || compareVersions(value, greatest) > 0) {
      greatest = value;
    }
  }
  return greatest;
}

/// The first version of each compat key of [source]'s `needs_features`, read
/// from the compat data [bcd] for the range's browser: a dotted number, `?`
/// when the data says only that the feature exists, or `never`. A key the data
/// lacks is a `no-data` problem of [range], added to [problems].
Map<String, String> featureVersions(
  RangeSource source,
  String range,
  Object? bcd,
  List<Problem> problems,
) {
  final (String, String)? track = trackOf(source);
  final Map<String, String> versions = <String, String>{};
  for (final String key in source.needsFeatures) {
    if (track == null || !_hasData(bcd, key)) {
      problems.add(Problem('no-data', 'ranges.$range: the data has no $key'));
      continue;
    }
    final Map<String, dynamic>? statement = _statement(_node(bcd, key)!, track.$2);
    versions[key] = statement == null ? 'never' : _version(statement['version_added']);
  }
  return versions;
}

/// A source file by its path and text.
typedef SourceFile = ({String path, String text});

final RegExp _outsideImport = RegExp(
  r'''^\s*(?:import|export)\s+['"](dart:ffi|dart:js_interop|dart:js_interop_unsafe|package:web/[^'"]*)['"]''',
  multiLine: true,
);

String _clean(String folder) {
  String out = folder;
  while (out.startsWith('./')) {
    out = out.substring(2);
  }
  while (out.endsWith('/')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

/// The problems the calls raise against the model: the problems of each of
/// [ranges] (default: every range of the model), each range once, through
/// [checkRanges]; `partial-support`, `stale-exception`, the three engine
/// problems and, for [files] the model's `source` folders hold,
/// `call-outside-seam`.
///
/// None is judged for a model without `seams` or `extra_calls`, but the engine
/// problems.
List<Problem> checkCalls(
  Model model,
  Lock? lock,
  List<SourceFile> files, {
  Iterable<String>? ranges,
}) {
  final List<Problem> problems = <Problem>[];
  final Seams? seams = model.seams;
  if (seams == null && model.extraCalls.isEmpty) {
    _checkEngines(model, lock, problems);
    return problems;
  }
  final List<LockCall> calls = lock?.calls ?? const <LockCall>[];
  problems.addAll(checkRanges(ranges ?? model.ranges.keys, (String range) {
    final List<Problem> found = <Problem>[];
    _rangeProblems(model, lock, range, model.ranges[range]!, calls, found);
    return found;
  }));
  for (final LockCall call in calls) {
    if (isExcepted(model, call)) {
      continue;
    }
    for (final String id in call.partial ?? const <String>[]) {
      problems.add(Problem('partial-support',
          '${call.call}: $id has it only in part from ${call.since?[id]}'));
    }
  }
  for (int i = 0; i < model.exceptions.length; i++) {
    final CallException exception = model.exceptions[i];
    final bool used = calls.any((LockCall c) {
      final String? bare = _exceptionKey(c);
      return bare != null && exception.covers(bare);
    });
    if (!used) {
      problems.add(Problem('stale-exception',
          'exceptions[$i]: no scanned call matches ${exception.calls.join(', ')}'));
    }
  }
  _checkEngines(model, lock, problems);
  final List<String> folders = <String>[
    for (final String f in seams?.all ?? const <String>[]) _clean(f),
  ];
  for (final SourceFile file in files) {
    final String path = _clean(file.path);
    if (folders.any((String f) => path.startsWith('$f/'))) {
      continue;
    }
    for (final RegExpMatch match in _outsideImport.allMatches(file.text)) {
      problems.add(Problem('call-outside-seam',
          '$path: imports ${match.group(1)}, outside every seam folder'));
    }
  }
  return problems;
}

/// The problems of the ranges that name another range's engine: the release
/// at the floor is not in the data (`engine-unknown`), runs another engine
/// (`engine-differs`) or an older version of it than the named range's floor
/// does (`engine-below-rows`). A range without a floor, and its named range
/// without one, are `no-floor`'s to report.
void _checkEngines(Model model, Lock? lock, List<Problem> problems) {
  if (lock == null) {
    return;
  }
  for (final MapEntry<String, RangeSource> entry in model.ranges.entries) {
    final String? named = entry.value.engineOf;
    if (named == null) {
      continue;
    }
    rangeEngineProblems(model, lock, entry.key, named, problems);
  }
}

/// Adds to [problems] the engine problems of two computed ranges: [range]'s
/// floor and [other]'s, read from [lock]. Adds nothing unless one of the two
/// names the other as its `engine_of`: an argued verdict whose `rests_on`
/// changes a cell's range is engine-checked only then.
void rangeEngineProblems(
  Model model,
  Lock lock,
  String range,
  String other,
  List<Problem> problems,
) {
  if (model.ranges[range]?.engineOf != other && model.ranges[other]?.engineOf != range) {
    return;
  }
  final RangeSource? statedRange = model.ranges[range];
  if (statedRange?.stated != null) {
    _statedEngineProblems(model, lock, range, statedRange!, other, problems);
    return;
  }
  final String? floor = effectiveFloor(model, lock, range);
  final String? otherFloor = effectiveFloor(model, lock, other);
  final (String, String)? track = trackOf(model.ranges[range]!);
  final (String, String)? otherTrack = trackOf(model.ranges[other]!);
  if (floor == null || otherFloor == null || track == null || otherTrack == null) {
    return;
  }
  final EngineRelease? own = engineReleaseAt(lock, track.$2, floor);
  final EngineRelease? theirs = engineReleaseAt(lock, otherTrack.$2, otherFloor);
  if (own == null) {
    problems.add(Problem('engine-unknown',
        'ranges.$range: the data has no release $floor of ${track.$2}'));
  }
  final String missing =
      'ranges.$other: the data has no release $otherFloor of ${otherTrack.$2}';
  if (theirs == null &&
      !problems.any((Problem p) => p.kind == 'engine-unknown' && p.message == missing)) {
    problems.add(Problem('engine-unknown', missing));
  }
  if (own == null || theirs == null) {
    return;
  }
  if (own.engine != theirs.engine) {
    problems.add(Problem('engine-differs',
        'ranges.$range: ${track.$2} $floor is ${own.engine}, but $other\'s floor ${otherTrack.$2} $otherFloor is ${theirs.engine}'));
  } else if (compareVersions(own.version, theirs.version) < 0) {
    problems.add(Problem('engine-below-rows',
        'ranges.$range: ${track.$2} $floor is ${own.engine} ${own.version}, older than ${theirs.engine} ${theirs.version} of $other\'s floor, the oldest a row runs'));
  }
}

/// The engine problems of a stated range [range] that names [other]'s engine:
/// the engine its source states (`engine-differs`, `engine-below-rows`) is
/// read against [other]'s floor in [lock].
void _statedEngineProblems(
  Model model,
  Lock lock,
  String range,
  RangeSource own,
  String other,
  List<Problem> problems,
) {
  final String? otherFloor = effectiveFloor(model, lock, other);
  final (String, String)? otherTrack = trackOf(model.ranges[other]!);
  if (otherFloor == null || otherTrack == null) {
    return;
  }
  final EngineRelease? theirs = engineReleaseAt(lock, otherTrack.$2, otherFloor);
  if (theirs == null) {
    problems.add(Problem('engine-unknown',
        'ranges.$other: the data has no release $otherFloor of ${otherTrack.$2}'));
    return;
  }
  final String states = '${own.engine} ${own.engineVersion}';
  if (own.engine != theirs.engine) {
    problems.add(Problem('engine-differs',
        'ranges.$range: its source states $states, but $other\'s floor ${otherTrack.$2} $otherFloor is ${theirs.engine}'));
  } else if (compareVersions(own.engineVersion!, theirs.version) < 0) {
    problems.add(Problem('engine-below-rows',
        'ranges.$range: its source states $states, older than ${theirs.engine} ${theirs.version} of $other\'s floor, the oldest a row runs'));
  }
}

/// The call problems of the range [name]: the computed checks of a computed
/// range, else each call of [calls] that comes after the range's floor
/// (`call-above-floor`). Used for every range of the model, and for the range a
/// cell that an argued verdict judges is in.
void _rangeProblems(
  Model model,
  Lock? lock,
  String name,
  RangeSource source,
  List<LockCall> calls,
  List<Problem> problems,
) {
  final (String, String)? track = trackOf(source);
  if (track == null) {
    return;
  }
  if (source.computed) {
    if (lock != null) {
      _checkComputed(model, lock, name, source, track, problems);
    }
    return;
  }
  final String? floor = effectiveFloor(model, lock, name);
  if (floor == null) {
    return;
  }
  for (final LockCall call in calls) {
    final String? value = call.since?[track.$2];
    if (!_ofKind(call, track.$1) ||
        (call.on != null && !call.on!.contains(track.$2)) ||
        value == null ||
        isExcepted(model, call) ||
        (value != 'never' && !_number.hasMatch(value))) {
      continue;
    }
    if (value == 'never' || compareVersions(value, floor) > 0) {
      problems.add(Problem('call-above-floor',
          '${call.call}: ${track.$2} has it from $value; the floor of $name is $floor'));
    }
  }
}

/// The call problems of the range [name] against [lock], as [checkCalls] gives
/// them for every range of the model.
List<Problem> rangeCallProblems(Model model, Lock lock, String name) {
  final List<Problem> problems = <Problem>[];
  _rangeProblems(model, lock, name, model.ranges[name]!, lock.calls ?? const <LockCall>[], problems);
  return problems;
}

/// The ranges whose calls are checked: every range of the model, then each
/// range an argued cell is in, in order and each once.
Set<String> rangesToCheck(Model model, Iterable<WorldReport> reports) {
  final Set<String> ranges = <String>{...model.ranges.keys};
  for (final WorldReport report in reports) {
    for (final CellVerdict verdict in report.verdicts) {
      if (verdict.verdict != Verdict.argued) {
        continue;
      }
      for (final Factor factor in report.world.factors) {
        final String? name = rangeNameFor(factor, verdict.cell.value);
        if (name != null) {
          ranges.add(name);
        }
      }
    }
  }
  return ranges;
}

/// The problems of [check] run once for each of [ranges]: a range that two
/// sources name is checked, and its problems printed, once.
List<Problem> checkRanges(
  Iterable<String> ranges,
  List<Problem> Function(String range) check,
) =>
    <Problem>[for (final String range in ranges.toSet()) ...check(range)];

/// The problems of one computed range: a call in no version, no floor at all,
/// and a model `floor` that raises nothing.
void _checkComputed(
  Model model,
  Lock lock,
  String name,
  RangeSource source,
  (String, String) track,
  List<Problem> problems,
) {
  final String? minimum = minimumFor(model, lock, name);
  if (minimum == 'never') {
    for (final LockCall call in lock.calls ?? const <LockCall>[]) {
      if (_ofKind(call, track.$1) &&
          call.since?[track.$2] == 'never' &&
          !isExcepted(model, call)) {
        problems.add(Problem('call-above-floor',
            '${call.call}: ${track.$2} has it in no version'));
      }
    }
    return;
  }
  if (effectiveFloor(model, lock, name) == null) {
    problems.add(Problem('no-floor',
        'ranges.$name: no call of the seams has a version for ${track.$2}, so the range has no floor; state the range instead'));
    return;
  }
  final String? raised = source.floor;
  if (raised != null &&
      minimum != null &&
      compareVersions(raised, minimum) <= 0) {
    problems.add(Problem('stale-floor',
        'ranges.$name: the calls already need $minimum; the floor $raised raises nothing, delete it and its why'));
  }
}

/// The call lines a lock must hold: the scanned [scanned] lines and one
/// `web need <key>` line for each need of the model, sorted as the scanner
/// sorts.
List<String> expectedLines(Model model, List<String> scanned) => <String>[
      ...scanned.where((String line) => !isFactLine(line)),
      for (final ExtraCall need in model.extraCalls) need.line,
    ]..sort();

/// Whether a scanner line is a fact (a native call's file, an import, a use, a
/// file) rather than a call.
bool isFactLine(String line) =>
    line.startsWith('native-at\t') ||
    line.startsWith('import\t') ||
    line.startsWith('export\t') ||
    line.startsWith('use\t') ||
    line.startsWith('file\t');

/// The file of each `runs_on` entry's pattern, as a regular expression.
RegExp _globOf(String pattern) => RegExp(
      '^${pattern.split('*').map(RegExp.escape).join('[^/]*')}\$',
    );

/// The `runs_on` entry whose pattern covers [file], or null when none does.
RunsOn? _entryOf(Model model, String file) {
  for (final RunsOn entry in model.seams?.runsOn ?? const <RunsOn>[]) {
    if (entry.files.any((String p) => _globOf(p).hasMatch(file))) {
      return entry;
    }
  }
  return null;
}

/// The systems [file] runs on: its `runs_on` entry's systems, or every tracked
/// system when no entry names it.
Set<String> systemsOfFile(Model model, String file, List<String> systems) =>
    (_entryOf(model, file)?.systems ?? systems).toSet();

/// The problems of the `runs_on` entries against the scanned [files] and the
/// [systems] the model tracks: a system that no range tracks, a pattern that
/// matches no file, and a file that two entries name.
List<Problem> runsOnProblems(Model model, List<String> files, List<String> systems) {
  final List<Problem> problems = <Problem>[];
  final List<RunsOn> entries = model.seams?.runsOn ?? const <RunsOn>[];
  for (final RunsOn entry in entries) {
    for (final String system in entry.systems) {
      if (!systems.contains(system)) {
        problems.add(Problem('runs-on-unknown-system',
            'seams.runs_on: ${entry.files.join(', ')} runs on $system, which no range tracks'));
      }
    }
    for (final String pattern in entry.files) {
      if (!files.any((String f) => _globOf(pattern).hasMatch(f))) {
        problems.add(Problem('stale-seam-entry',
            'seams.runs_on: $pattern matches no file of the seams'));
      }
    }
  }
  for (final String file in files) {
    final List<String> named = <String>[
      for (final RunsOn entry in entries)
        if (entry.files.any((String p) => _globOf(p).hasMatch(file))) entry.files.join(', '),
    ];
    if (named.length > 1) {
      problems.add(Problem('runs-on-overlap', '$file is named by two entries: ${named.join(' and ')}'));
    }
  }
  return problems;
}

/// The wall of `runs_on` (`narrow-file-reached`). A file that runs on fewer systems
/// than the file it reaches may be reached only by a file that runs on no more than
/// it. A file in a native folder may reach it only as a selector: each use of its
/// names sits under a strict platform guard whose systems lie inside its own set.
/// Any other reach is a problem, naming both files.
List<Problem> narrowedProblems(Model model, List<String> facts, List<String> systems) {
  final List<Problem> problems = <Problem>[];
  final List<String> folders = model.seams?.native ?? const <String>[];
  bool underSeam(String file) => folders.any((String f) => file.startsWith('$f/'));
  bool narrowed(String file) => _entryOf(model, file) != null;
  bool wider(String from, String to) =>
      systemsOfFile(model, from, systems).difference(systemsOfFile(model, to, systems)).isNotEmpty;
  for (final String fact in facts) {
    final List<String> parts = fact.split('\t');
    if (parts.first == 'import') {
      final String from = parts[1];
      final String to = parts[2];
      if (from != to && narrowed(to) && wider(from, to) && !underSeam(from)) {
        problems.add(Problem('narrow-file-reached',
            '$from imports $to, which runs on ${systemsOfFile(model, to, systems).join(', ')} only, '
            'and $from runs on more; only a selector in a native folder may import it'));
      }
    } else if (parts.first == 'export') {
      // A file may import a narrowed file, never re-export it: anything that reaches
      // the narrowed file through this file would reach it unguarded.
      final String from = parts[1];
      final String to = parts[2];
      if (from != to && narrowed(to) && wider(from, to)) {
        problems.add(Problem('narrow-file-reached',
            '$from re-exports $to, which runs on ${systemsOfFile(model, to, systems).join(', ')} only, '
            'and $from runs on more; a file may import a narrowed file, never re-export it'));
      }
    } else if (parts.first == 'use') {
      final String from = parts[1];
      final String to = parts[2];
      final String guard = parts[3];
      if (from == to || !narrowed(to) || !wider(from, to) || !underSeam(from)) {
        continue;
      }
      final Set<String> reached = systemsOfFile(model, to, systems);
      if (guard == '-') {
        problems.add(Problem('narrow-file-reached',
            '$from uses a name of $to with no platform guard; $to runs on ${reached.join(', ')} only'));
      } else if (guard == '?') {
        problems.add(Problem('narrow-file-reached',
            '$from uses a name of $to under a test the wall cannot read; write Platform.isX, or several joined by ||'));
      } else if (!guard.split(',').every(reached.contains)) {
        problems.add(Problem('narrow-file-reached',
            '$from guards its use of $to with $guard, wider than $to, which runs on ${reached.join(', ')} only'));
      }
    }
  }
  return problems;
}

/// The systems each native symbol runs on, from the files that make its calls:
/// the union of [systemsOfFile] over them. A symbol with no fact is absent, so it
/// counts for every tracked system.
Map<String, Set<String>> onBySymbol(Model model, List<String> facts, List<String> systems) {
  final Map<String, Set<String>> on = <String, Set<String>>{};
  for (final String fact in facts) {
    if (!fact.startsWith('native-at\t')) {
      continue;
    }
    final List<String> parts = fact.split('\t');
    on.putIfAbsent(parts[1], () => <String>{}).addAll(systemsOfFile(model, parts[2], systems));
  }
  return on;
}

/// What `check` says of `seams.runs_on` against [lock]: the systems each native call
/// counts for, by the files of [facts] that make it, differ from the ones the lock was
/// written with. A file that no entry names counts for every tracked system, so one that
/// was forgotten is named, with its calls the lock has for fewer or not at all. The lock
/// itself is what the calls are compared with, so nothing is fetched and no second list is
/// kept. A model with no entry has nothing to compare.
List<Problem> lockedSystemProblems(
    Model model, List<String> facts, Lock lock, List<String> systems) {
  if ((model.seams?.runsOn ?? const <RunsOn>[]).isEmpty) {
    return const <Problem>[];
  }
  const String kind = 'native symbol ';
  final Map<String, Set<String>> held = <String, Set<String>>{
    for (final LockCall call in lock.calls ?? const <LockCall>[])
      if (call.call.startsWith(kind)) call.call.substring(kind.length): call.on ?? systems.toSet(),
  };
  final Map<String, Set<String>> now = onBySymbol(model, facts, systems);
  String list(Iterable<String> names) => (names.toList()..sort()).join(', ');
  final Set<String> differ = <String>{
    for (final MapEntry<String, Set<String>> entry in now.entries)
      if (held[entry.key] == null ||
          held[entry.key]!.length != entry.value.length ||
          !held[entry.key]!.containsAll(entry.value))
        entry.key,
  };
  final Map<String, Set<String>> unnamed = <String, Set<String>>{};
  for (final String fact in facts) {
    final List<String> parts = fact.split('\t');
    if (parts.first == 'native-at' && differ.contains(parts[1]) && _entryOf(model, parts[2]) == null) {
      unnamed.putIfAbsent(parts[2], () => <String>{}).add(parts[1]);
    }
  }
  final Set<String> said = <String>{for (final Set<String> calls in unnamed.values) ...calls};
  return <Problem>[
    for (final MapEntry<String, Set<String>> file in unnamed.entries)
      Problem('stale-lock',
          '${file.key}: no seams.runs_on entry names it, so its call${file.value.length == 1 ? '' : 's'} '
          '${list(file.value)} count${file.value.length == 1 ? 's' : ''} for ${list(systems)}, and the lock has '
          '${_heldFor(file.value, held, list)}; name the file if it runs on fewer systems, then run lock'),
    for (final String symbol in differ.difference(said))
      if (held[symbol] != null)
        Problem('stale-lock',
            'native symbol $symbol: the files that call it run on ${list(now[symbol]!)}, and the lock has it for '
            '${list(held[symbol]!)}; run lock'),
  ];
}

/// The words for the systems the lock has [calls] for.
String _heldFor(Set<String> calls, Map<String, Set<String>> held,
    String Function(Iterable<String>) list) {
  final Set<String> known = <String>{for (final String call in calls) ...?held[call]};
  if (known.isEmpty) {
    return calls.length == 1 ? 'no such call' : 'none of them';
  }
  return calls.length == 1 ? 'it for ${list(known)}' : 'them for ${list(known)} at most';
}

/// The files the scan saw, from the `file` facts.
List<String> scannedFiles(List<String> scanned) => <String>[
      for (final String line in scanned)
        if (line.startsWith('file\t')) line.substring('file\t'.length),
    ];

/// Whether the lock's need calls hold exactly the model's needs and their
/// reasons, line by line.
bool needsMatch(Model model, Lock lock) {
  final Map<String, String?> held = <String, String?>{
    for (final LockCall call in lock.calls ?? const <LockCall>[])
      if (call.call.startsWith('web need ')) call.call: call.note,
  };
  if (held.length != model.extraCalls.length) {
    return false;
  }
  return model.extraCalls.every((ExtraCall n) => held.containsKey(n.line) && held[n.line] == n.why);
}

/// The scanner's lines of a lock's calls.
List<String> callLines(Lock lock) =>
    <String>[for (final LockCall call in lock.calls ?? const <LockCall>[]) call.call];
