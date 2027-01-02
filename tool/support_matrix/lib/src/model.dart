/// Reads a support model from its YAML text.
library;

import 'package:yaml/yaml.dart';

import 'permissions.dart';
import 'hardware.dart';
import 'places.dart';
import 'types.dart';

/// Parses [yamlText] into a [Model].
///
/// [places] is the tool's table of labels and machines, read from its data
/// file by the caller; a runner key it knows takes that title when the model
/// gives none.
///
/// Throws a [FormatException] whose message starts with the path of the
/// offending key, such as `worlds.web.factors.browser.from: ...`.
Model parseModel(String yamlText,
    {Places places = const Places()}) {
  final Map<String, String> runnerLabels = places.titles;
  final Object? root = _load(yamlText);
  final Map<String, Object?> top = _map(root, '');
  if (top.containsKey('paths')) {
    throw const FormatException(
        'paths: replaced by unread:, the files no row reads; remove paths and list them there');
  }
  _only(top, '', const <String>{
    'roadmap',
    'generated',
    'lock',
    'doc',
    'doc_link',
    'probe',
    'row_steps',
    'strangers_source',
    'row_keys',
    'ranges',
    'claims',
    'seams',
    'source',
    'names',
    'extra_calls',
    'exceptions',
    'runners',
    'unread',
    'virtual_macs',
    'checks',
    'worlds',
    'rows',
  });

  final Map<String, RangeSource> ranges = <String, RangeSource>{};
  if (top.containsKey('ranges')) {
    final Map<String, Object?> rangesIn = _map(top['ranges'], 'ranges');
    for (final MapEntry<String, Object?> entry in rangesIn.entries) {
      final String at = 'ranges.${entry.key}';
      _name(entry.key, at);
      ranges[entry.key] = _rangeSource(entry.value, at);
    }
  }
  _checkEngineOf(ranges);
  final Set<String> rangeNames = ranges.keys.toSet();

  final List<Claim> claims = <Claim>[];
  if (top.containsKey('claims')) {
    final List<Object?> items = _list(top['claims'], 'claims');
    for (int i = 0; i < items.length; i++) {
      final String at = 'claims[$i]';
      final Map<String, Object?> item = _map(items[i], at);
      _only(item, at, const <String>{'target', 'range'});
      final String range = _string(_need(item, at, 'range'), '$at.range');
      _known(range, rangeNames, '$at.range');
      claims.add(Claim(
        _safe(_string(_need(item, at, 'target'), '$at.target'), '$at.target',
            templates: false),
        range,
      ));
    }
  }

  String? lock;
  if (top.containsKey('lock')) {
    lock = _string(top['lock'], 'lock');
    if (lock.trim().isEmpty) {
      throw const FormatException('lock: is empty');
    }
  }

  String? doc;
  if (top.containsKey('doc')) {
    doc = _string(top['doc'], 'doc');
    if (doc.trim().isEmpty) {
      throw const FormatException('doc: is empty');
    }
  }

  DocLink? docLink;
  if (top.containsKey('doc_link')) {
    if (doc == null) {
      throw const FormatException('doc_link: needs doc');
    }
    if (claims.isEmpty) {
      throw const FormatException('doc_link: needs claims');
    }
    final Map<String, Object?> map = _map(top['doc_link'], 'doc_link');
    _only(map, 'doc_link', const <String>{'repository'});
    String? repository;
    if (map.containsKey('repository')) {
      repository = _string(map['repository'], 'doc_link.repository');
      if (repository.trim().isEmpty) {
        throw const FormatException('doc_link.repository: is empty');
      }
    }
    docLink = DocLink(repository);
  }

  String? probe;
  if (top.containsKey('probe')) {
    probe = _string(top['probe'], 'probe');
    if (probe.trim().isEmpty) {
      throw const FormatException('probe: is empty');
    }
    if (!top.containsKey('seams') && !top.containsKey('extra_calls')) {
      throw const FormatException('probe: needs seams or extra_calls');
    }
  }

  ({String folder, String prepare}) strangersSource = (folder: '.', prepare: '');
  if (top.containsKey('strangers_source')) {
    final Map<String, Object?> map = _map(top['strangers_source'], 'strangers_source');
    _only(map, 'strangers_source', const <String>{'folder', 'prepare'});
    final String folder = map.containsKey('folder')
        ? _string(map['folder'], 'strangers_source.folder')
        : '.';
    final String prepare = map.containsKey('prepare')
        ? _string(map['prepare'], 'strangers_source.prepare')
        : '';
    if (!RegExp(r'^(\.|[A-Za-z0-9][A-Za-z0-9._-]*)$').hasMatch(folder)) {
      throw const FormatException(
          "strangers_source.folder: is '.' or one folder's name");
    }
    if (prepare.isNotEmpty &&
        !RegExp(r'^[A-Za-z0-9._/=:-]+( [A-Za-z0-9._/=:-]+)*$').hasMatch(prepare)) {
      throw const FormatException(
          'strangers_source.prepare: is words split at single spaces; no quote and no operator');
    }
    strangersSource = (folder: folder, prepare: prepare);
  }
  String? rowSteps;
  if (top.containsKey('row_steps')) {
    rowSteps = _string(top['row_steps'], 'row_steps');
    if (rowSteps.trim().isEmpty) {
      throw const FormatException('row_steps: is empty');
    }
  }

  String? rowKeys;
  if (top.containsKey('row_keys')) {
    rowKeys = _string(top['row_keys'], 'row_keys');
    if (rowKeys.trim().isEmpty) {
      throw const FormatException('row_keys: is empty');
    }
  }

  final Map<String, Runner> runners = <String, Runner>{};
  final Map<String, Object?> runnersIn =
      _map(_need(top, '', 'runners'), 'runners');
  for (final MapEntry<String, Object?> entry in runnersIn.entries) {
    _name(entry.key, 'runners.${entry.key}');
    runners[entry.key] = _runner(
        entry.value, entry.key, 'runners.${entry.key}', rangeNames, runnerLabels);
  }
  final List<String>? unread =
      top.containsKey('unread') ? _unreadPatterns(top['unread']) : null;

  final Map<String, Object?> worldsIn = _map(_need(top, '', 'worlds'), 'worlds');
  final Map<String, Object?> checksIn = _map(_need(top, '', 'checks'), 'checks');
  final Map<String, Check> checks = <String, Check>{
    for (final MapEntry<String, Object?> entry in checksIn.entries)
      entry.key: _check(
        entry.key,
        entry.value,
        'checks.${entry.key}',
        worldsIn.keys.toSet(),
        places,
      ),
  };

  final List<World> worlds = <World>[
    for (final MapEntry<String, Object?> entry in worldsIn.entries)
      _world(entry.key, entry.value, checks, rangeNames, doc != null, places),
  ];
  _checkListedCards(worlds, ranges);
  for (final MapEntry<String, Runner> runner in runners.entries) {
    for (final World world in worlds) {
      for (final Factor factor in world.factors) {
        final String? stated = runner.value.at[factor.name];
        if (stated != null && factor.found && factor.values.any((FactorValue v) => v.name == stated && v.hardware != null)) {
          throw FormatException(
              'runners.${runner.key}.at.${factor.name}: "$stated" is found by the draw; a label cannot promise it');
        }
      }
    }
  }

  final List<RowSpec> rows = <RowSpec>[];
  if (top.containsKey('rows')) {
    final List<Object?> items = _list(top['rows'], 'rows');
    for (int i = 0; i < items.length; i++) {
      final String at = 'rows[$i]';
      final Map<String, Object?> item = _map(items[i], at);
      if (item.containsKey('class')) {
        throw FormatException(
            '$at.class: a row entry takes no class; a row is classed by what it proves, and a typed class is a table\'s class column with a why column');
      }
      _only(item, at, const <String>{'cell', 'runner', 'timeout_minutes', 'virtual_mac_minutes', 'no_virtual_mac', 'roadmap', 'hardware'});
      rows.add(RowSpec(
        _string(_need(item, at, 'cell'), '$at.cell'),
        _string(_need(item, at, 'runner'), '$at.runner'),
        item.containsKey('timeout_minutes') ? _int(item['timeout_minutes'], '$at.timeout_minutes') : null,
        _virtualMacMinutes(item, at),
        _noVirtualMac(item, at),
        _roadmap(item, at),
        _hardware(item, at, places),
      ));
    }
  }

  String? roadmap;
  if (top.containsKey('roadmap')) {
    roadmap = _string(top['roadmap'], 'roadmap');
  }
  final List<String> generated = top.containsKey('generated')
      ? _texts(top['generated'], 'generated')
      : <String>[];
  final Set<String> variants = <String>{
    for (final World world in worlds)
      for (final Factor factor in world.factors) ...factor.valueNames,
  };
  return Model(
    runners,
    checks,
    worlds,
    rows,
    roadmap,
    generated,
    lock: lock,
    doc: doc,
    docLink: docLink,
    probe: probe,
    rowSteps: rowSteps,
    strangersSource: strangersSource,
    rowKeys: rowKeys,
    ranges: ranges,
    claims: claims,
    seams: top.containsKey('seams') ? _seams(top['seams']) : null,
    source: top.containsKey('source')
        ? _folders(top['source'], 'source')
        : const <String>['lib'],
    names: top.containsKey('names') ? _namesMap(top['names']) : const <String, String>{},
    extraCalls: top.containsKey('extra_calls') ? _needs(top['extra_calls']) : const <ExtraCall>[],
    exceptions: top.containsKey('exceptions')
        ? _exceptions(top['exceptions'], variants)
        : const <CallException>[],
    unread: unread,
    places: places,
    virtualMacs: top.containsKey('virtual_macs')
        ? _flag(top['virtual_macs'], 'virtual_macs')
        : false,
  );
}

/// The ask of [map]'s `hardware`, or null; see [parseHardware].
Hardware? _hardware(Map<String, Object?> map, String path, Places places, {bool claim = false}) =>
    map.containsKey('hardware')
        ? parseHardware(_plain(map['hardware']), '$path.hardware', places, claim: claim)
        : null;

/// [node] as plain maps and lists, as [parseHardware] reads them.
Object? _plain(Object? node) => switch (node) {
      final Map<Object?, Object?> m => <String, Object?>{
          for (final MapEntry<Object?, Object?> e in m.entries) '${e.key}': _plain(e.value),
        },
      final List<Object?> l => <Object?>[for (final Object? e in l) _plain(e)],
      _ => node,
    };

/// The workflow file names of [map]'s [key] (`also_in`, `only_in`); empty when
/// the check has none.
List<String> _workflowNames(Map<String, Object?> map, String key, String path) {
  if (!map.containsKey(key)) {
    return const <String>[];
  }
  final List<String> names = _texts(map[key], '$path.$key');
  if (names.isEmpty) {
    throw FormatException('$path.$key: names at least one workflow');
  }
  final RegExp file = RegExp(r'^[A-Za-z0-9._-]+\.ya?ml$');
  for (final String name in names) {
    if (!file.hasMatch(name)) {
      throw FormatException(
          "$path.$key: \"$name\" is not a workflow's file name; name the workflow's file, such as release.yml");
    }
  }
  if (names.toSet().length != names.length) {
    throw FormatException('$path.$key: names a workflow twice');
  }
  return names;
}

/// The `no_virtual_mac` of a check or a row: why it never runs in a machine, one
/// line, or null when it states none.
String? _noVirtualMac(Map<String, Object?> map, String path) {
  if (!map.containsKey('no_virtual_mac')) {
    return null;
  }
  final String why = _string(map['no_virtual_mac'], '$path.no_virtual_mac');
  if (why.trim().isEmpty) {
    final String what = path.startsWith('checks.') ? 'the check\'s rows' : 'the row';
    throw FormatException('$path.no_virtual_mac: is empty; say why $what cannot run in a machine');
  }
  if (why != why.trim() || _hasControl(why)) {
    throw FormatException('$path.no_virtual_mac: must be one line without a control character');
  }
  return why;
}

/// The `roadmap` of a check or a row: the roadmap text that names the work behind
/// its `no_virtual_mac`, without which there is nothing for it to name.
String? _roadmap(Map<String, Object?> map, String path) {
  if (!map.containsKey('roadmap')) {
    return null;
  }
  if (!map.containsKey('no_virtual_mac')) {
    final String who = path.startsWith('checks.') ? 'the check' : 'the row';
    throw FormatException('$path.roadmap: names the roadmap line of no_virtual_mac, which $who does not state');
  }
  return _string(map['roadmap'], '$path.roadmap');
}

/// The `virtual_mac_minutes` of a check or a row: a whole number above 0, or null
/// when it states none.
int? _virtualMacMinutes(Map<String, Object?> map, String path) {
  if (!map.containsKey('virtual_mac_minutes')) {
    return null;
  }
  final int minutes = _int(map['virtual_mac_minutes'], '$path.virtual_mac_minutes');
  if (minutes < 1) {
    throw FormatException('$path.virtual_mac_minutes: must be a whole number of minutes above 0');
  }
  return minutes;
}

/// The patterns of the `unread` key: non-empty text, none holding a control
/// character. What they match is checked by `check`, against the tracked files.
List<String> _unreadPatterns(Object? node) {
  final List<Object?> items = _list(node, 'unread');
  final List<String> patterns = <String>[];
  for (int i = 0; i < items.length; i++) {
    final Object? item = items[i];
    if (item is! String || item.isEmpty || _hasControl(item)) {
      throw FormatException('unread[$i]: must be a non-empty pattern');
    }
    patterns.add(item);
  }
  return patterns;
}

Seams _seams(Object? node) {
  final Map<String, Object?> map = _map(node, 'seams');
  _only(map, 'seams', const <String>{'web', 'native', 'runs_on'});
  return Seams(
    web: map.containsKey('web')
        ? _folders(map['web'], 'seams.web')
        : const <String>[],
    native: map.containsKey('native')
        ? _folders(map['native'], 'seams.native')
        : const <String>[],
    runsOn: _runsOn(map['runs_on']),
  );
}

/// The `runs_on` entries of the seams: each names files and the systems they run on.
List<RunsOn> _runsOn(Object? node) {
  if (node == null) {
    return const <RunsOn>[];
  }
  if (node is! List) {
    throw const FormatException('seams.runs_on: must be a list');
  }
  final List<RunsOn> out = <RunsOn>[];
  for (int i = 0; i < node.length; i++) {
    final String at = 'seams.runs_on[$i]';
    final Map<String, Object?> map = _map(node[i], at);
    _only(map, at, const <String>{'files', 'systems'});
    final List<String> files = _texts(map['files'], '$at.files');
    final List<String> systems = _texts(map['systems'], '$at.systems');
    if (files.isEmpty || systems.isEmpty) {
      throw FormatException('$at: needs files and systems');
    }
    for (final String system in systems) {
      if (!_systemId.hasMatch(system)) {
        throw FormatException('$at.systems: "$system" is not a system id');
      }
    }
    out.add(RunsOn(files, systems));
  }
  return out;
}

final RegExp _systemId = RegExp(r'^[a-z][a-z0-9_-]*$');

List<String> _folders(Object? node, String path) {
  final List<String> folders = _texts(node, path);
  for (int i = 0; i < folders.length; i++) {
    if (folders[i].trim().isEmpty || _hasControl(folders[i])) {
      throw FormatException('$path[$i]: must be a folder name');
    }
  }
  return folders;
}

final RegExp _interfacePattern = RegExp(r'^[A-Za-z0-9_]+(\.[A-Za-z0-9_$]+)?$');
final RegExp _callPattern =
    RegExp(r'^[A-Za-z0-9_]+(\.[A-Za-z0-9_$]+)*(\.\*)?$');

List<ExtraCall> _needs(Object? node) {
  final List<Object?> items = _list(node, 'extra_calls');
  final List<ExtraCall> out = <ExtraCall>[];
  for (int i = 0; i < items.length; i++) {
    final String at = 'extra_calls[$i]';
    final Map<String, Object?> item = _map(items[i], at);
    _only(item, at, const <String>{'key', 'why'});
    final String key = _string(_need(item, at, 'key'), '$at.key');
    if (key.trim().isEmpty) {
      throw FormatException('$at.key: is empty');
    }
    if (key.split('.').any((String part) => part.trim().isEmpty)) {
      throw FormatException('$at.key: "$key" has an empty part');
    }
    if (_hasControl(key) || key.contains(' ')) {
      throw FormatException('$at.key: "$key" may not hold a space or a control character');
    }
    if (key.startsWith('api.')) {
      throw FormatException(
          '$at.key: a browser API of the package\'s own code belongs in a seam folder, where the scan finds it');
    }
    if (out.any((ExtraCall n) => n.key == key)) {
      throw FormatException('$at.key: "$key" is listed twice');
    }
    out.add(ExtraCall(key, _why(item, at)));
  }
  return out;
}

Map<String, String> _namesMap(Object? node) {
  final Map<String, String> names = _textMap(node, 'names');
  for (final MapEntry<String, String> entry in names.entries) {
    final String at = 'names.${entry.key}';
    if (entry.key.trim().isEmpty) {
      throw const FormatException('names: has an empty name');
    }
    if (entry.value != 'builtin' && !_interfacePattern.hasMatch(entry.value)) {
      throw FormatException(
          '$at: "${entry.value}" is not builtin, <Interface> or <Interface>.<member>');
    }
  }
  return names;
}

List<CallException> _exceptions(Object? node, Set<String> variants) {
  final List<Object?> items = _list(node, 'exceptions');
  final List<CallException> out = <CallException>[];
  for (int i = 0; i < items.length; i++) {
    final String at = 'exceptions[$i]';
    final Map<String, Object?> item = _map(items[i], at);
    _only(item, at, const <String>{'call', 'how', 'why', 'variant'});
    final Object? raw = _need(item, at, 'call');
    final List<String> calls = raw is YamlList
        ? _texts(raw, '$at.call')
        : <String>[_string(raw, '$at.call')];
    if (calls.isEmpty) {
      throw FormatException('$at.call: needs at least one pattern');
    }
    for (int j = 0; j < calls.length; j++) {
      if (!_callPattern.hasMatch(calls[j])) {
        throw FormatException(
            '$at.call: "${calls[j]}" is not a data key without its api. start (<Interface>, <Interface>.<member>) or the key of a need, with an optional trailing .*');
      }
    }
    final String howName = _string(_need(item, at, 'how'), '$at.how');
    final ExceptionHow how;
    switch (howName) {
      case 'detected':
        how = ExceptionHow.detected;
      case 'ignored':
        how = ExceptionHow.ignored;
      default:
        throw FormatException('$at.how: must be "detected" or "ignored", got "$howName"');
    }
    String? variant;
    if (how == ExceptionHow.detected) {
      variant = _text(_need(item, at, 'variant'), '$at.variant');
      if (!variants.contains(variant)) {
        throw FormatException('$at.variant: "$variant" is not a value of any factor');
      }
    } else if (item.containsKey('variant')) {
      throw FormatException('$at.variant: an ignored call has none');
    }
    out.add(CallException(calls, how, _why(item, at), variant));
  }
  return out;
}

String? _releases(Map<String, Object?> map, String path) =>
    map.containsKey('releases') ? _string(map['releases'], '$path.releases') : null;

RangeSource _rangeSource(Object? node, String path) {
  final Map<String, Object?> map = _map(node, path);
  final String? tracks = map.containsKey('tracks')
      ? _tracks(_string(map['tracks'], '$path.tracks'), '$path.tracks')
      : null;
  if (map.containsKey('flutter')) {
    _only(map, path, const <String>{'flutter', 'tracks', 'releases'});
    return RangeSource(
      flutter: _string(map['flutter'], '$path.flutter'),
      releases: _releases(map, path),
      tracks: tracks,
    );
  }
  if (map.containsKey('stated') || map.containsKey('source')) {
    _only(map, path, const <String>{
      'stated', 'arch', 'source', 'tracks', 'engine_of', 'engine', 'engine_version',
      'releases',
    });
    final bool named = map.containsKey('engine_of');
    if (!named && (map.containsKey('engine') || map.containsKey('engine_version'))) {
      throw FormatException('$path: engine and engine_version need engine_of');
    }
    return RangeSource(
      stated: _safe(_string(_need(map, path, 'stated'), '$path.stated'),
          '$path.stated',
          templates: false),
      arch: _safe(_string(_need(map, path, 'arch'), '$path.arch'), '$path.arch',
          templates: false),
      source: _string(_need(map, path, 'source'), '$path.source'),
      releases: _releases(map, path),
      tracks: tracks,
      engineOf: named ? _string(map['engine_of'], '$path.engine_of') : null,
      engine: named ? _string(_need(map, path, 'engine'), '$path.engine') : null,
      engineVersion: named
          ? _dottedNumber(_string(_need(map, path, 'engine_version'), '$path.engine_version'),
              '$path.engine_version')
          : null,
    );
  }
  _only(map, path, const <String>{
    'tracks', 'arch', 'floor', 'why', 'engine_of', 'needs_features',
  });
  _need(map, path, 'tracks');
  if (map.containsKey('floor') && !map.containsKey('why')) {
    throw FormatException('${_join(path, 'why')}: is missing');
  }
  if (map.containsKey('why') && !map.containsKey('floor')) {
    throw FormatException('${_join(path, 'floor')}: is missing');
  }
  return RangeSource(
    arch: map.containsKey('arch')
        ? _safe(_string(map['arch'], '$path.arch'), '$path.arch',
            templates: false)
        : '',
    tracks: tracks,
    floor: map.containsKey('floor')
        ? _floor(_text(map['floor'], '$path.floor'), '$path.floor')
        : null,
    why: map.containsKey('why') ? _why(map, path) : null,
    engineOf: map.containsKey('engine_of')
        ? _string(map['engine_of'], '$path.engine_of')
        : null,
    needsFeatures: map.containsKey('needs_features')
        ? _features(map, path, tracks)
        : const <String>[],
  );
}

/// The `needs_features` of a computed range: a non-empty list of compat keys,
/// each text without a space, none twice, on a range that tracks `bcd/...`.
List<String> _features(Map<String, Object?> map, String path, String? tracks) {
  final String at = _join(path, 'needs_features');
  if (!(tracks ?? '').startsWith('bcd/')) {
    throw FormatException('$at: only a range that tracks bcd/... has features in the compat data');
  }
  final Object? node = map['needs_features'];
  if (node is! List<Object?> || node.isEmpty) {
    throw FormatException('$at: needs a non-empty list of compat keys');
  }
  final List<String> keys = <String>[];
  for (int i = 0; i < node.length; i++) {
    final String key = _string(node[i], '$at[$i]');
    if (key.isEmpty || key.contains(' ')) {
      throw FormatException('$at[$i]: "$key" is not a compat key');
    }
    if (keys.contains(key)) {
      throw FormatException('$at[$i]: "$key" is listed twice');
    }
    keys.add(key);
  }
  return keys;
}

/// [text] as a dotted number, or a FormatException at [at].
String _dottedNumber(String text, String at) {
  if (!RegExp(r'^\d+(\.\d+)*$').hasMatch(text)) {
    throw FormatException('$at: must be a dotted number');
  }
  return text;
}

/// Throws unless every `engine_of` of [ranges] names another computed range
/// that tracks `bcd/...` and has no `engine_of` itself, and the range that
/// has it tracks `bcd/...` too.
void _checkEngineOf(Map<String, RangeSource> ranges) {
  for (final MapEntry<String, RangeSource> entry in ranges.entries) {
    final String? named = entry.value.engineOf;
    if (named == null) {
      continue;
    }
    final String at = 'ranges.${entry.key}.engine_of';
    if (entry.value.stated == null && !(entry.value.tracks ?? '').startsWith('bcd/')) {
      throw FormatException(
          '$at: only a range that tracks bcd/... has an engine in the compat data');
    }
    final RangeSource? other = ranges[named];
    if (other == null) {
      throw FormatException('$at: "$named" is not a range');
    }
    if (named == entry.key) {
      throw FormatException('$at: a range is not its own engine');
    }
    if (!other.computed || !(other.tracks ?? '').startsWith('bcd/')) {
      throw FormatException(
          '$at: "$named" is not a computed range that tracks bcd/...');
    }
    if (other.engineOf != null) {
      throw FormatException(
          '$at: "$named" has an engine_of itself; name the range it ends in');
    }
  }
}

final RegExp _tracksPattern = RegExp(r'^(bcd|native)/[A-Za-z0-9][A-Za-z0-9_-]*$');

/// Throws unless [text] is `bcd/<browser id>` or `native/<system id>`.
String _tracks(String text, String path) {
  if (!_tracksPattern.hasMatch(text)) {
    throw FormatException(
        '$path: "$text" is not bcd/<browser id> or native/<system id>');
  }
  return text;
}

/// Throws unless [text] is a dotted number.
String _floor(String text, String path) {
  if (!_versionPattern.hasMatch(text)) {
    throw FormatException('$path: "$text" is not a dotted number');
  }
  return text;
}

final RegExp _namePattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');
final RegExp _templatePattern = RegExp(r'\{(floor|newest)\}');
final RegExp _versionPattern = RegExp(r'^\d+(\.\d+)*$');

/// Throws unless [name] is a name that is safe to write into a generated
/// file.
String _name(String name, String path) {
  if (!_namePattern.hasMatch(name)) {
    throw FormatException(
        '$path: "$name" is not a name (letters, digits, . _ -, starting with a letter or digit)');
  }
  return name;
}

bool _hasControl(String text) =>
    text.codeUnits.any((int c) => c < 0x20 || c == 0x7f);

/// Throws unless [text] is safe to write into a generated file: no `"`, `\`,
/// `#` or control character, and no brace outside the templates `{floor}` and
/// `{newest}`, which only a text with [templates] may hold.
String _safe(String text, String path, {required bool templates}) {
  if (text.contains('"') || text.contains(r'\') || text.contains('#')) {
    throw FormatException('$path: may not hold a ", a \\ or a #');
  }
  if (_hasControl(text)) {
    throw FormatException('$path: may not hold a control character');
  }
  final String rest = text.replaceAll(_templatePattern, '');
  if (rest != text && !templates) {
    throw FormatException('$path: a template needs a range on the factor');
  }
  if (rest.contains('{') || rest.contains('}')) {
    throw FormatException('$path: may not hold a { or a } outside {floor} and {newest}');
  }
  return text;
}

String _known(String range, Set<String> rangeNames, String path) {
  if (!rangeNames.contains(range)) {
    throw FormatException('$path: there is no range "$range"');
  }
  return range;
}

Object? _load(String yamlText) {
  try {
    return loadYaml(yamlText);
  } on YamlException catch (error) {
    throw FormatException('yaml: ${error.message}');
  }
}

Runner _runner(
  Object? node,
  String key,
  String path,
  Set<String> rangeNames,
  Map<String, String> runnerLabels,
) {
  final Map<String, Object?> map = _map(node, path);
  _only(map, path,
      const <String>{'title', 'at', 'versions', 'scarce', 'ceiling', 'slowdown'});
  int? ceiling;
  if (map.containsKey('ceiling')) {
    ceiling = _int(map['ceiling'], '$path.ceiling');
    if (ceiling < 1) {
      throw FormatException('$path.ceiling: must be a whole number of minutes above 0');
    }
  }
  final int? slowdown = _slow(map, path);
  final Map<String, String> versions = <String, String>{};
  if (map.containsKey('versions')) {
    final Map<String, String> given = _textMap(map['versions'], '$path.versions');
    for (final MapEntry<String, String> entry in given.entries) {
      final String at = '$path.versions.${entry.key}';
      _known(entry.key, rangeNames, at);
      if (!_versionPattern.hasMatch(entry.value)) {
        throw FormatException('$at: "${entry.value}" is not a dotted number');
      }
      versions[entry.key] = entry.value;
    }
  }
  String? scarce;
  if (map.containsKey('scarce')) {
    scarce = _string(map['scarce'], '$path.scarce');
    if (scarce.trim().isEmpty) {
      throw FormatException('$path.scarce: is empty; state the reason and its source');
    }
    if (scarce != scarce.trim() ||
        _hasControl(scarce) ||
        scarce.contains('"') ||
        scarce.contains(r'\')) {
      throw FormatException(
          '$path.scarce: must be one line without a ", a \\ or a control character');
    }
  }
  // A key the tool's runner table knows takes the standard title when the
  // model gives none, and a title it does give must equal the table (a
  // problem in `check`, so the message names the standard title).
  final String? standard = runnerLabels[key];
  final String title;
  if (map.containsKey('title')) {
    title = _safe(_string(map['title'], '$path.title'), '$path.title',
        templates: false);
  } else if (standard != null) {
    title = standard;
  } else {
    throw FormatException('$path.title: is missing');
  }
  return Runner(
    title,
    _textMap(_need(map, path, 'at'), '$path.at'),
    versions,
    scarce,
    ceiling,
    slowdown,
  );
}

/// Reads a `slowdown` key of a runner or a factor value: a whole number above 0,
/// or null when the node states none.
int? _slow(Map<String, Object?> map, String path) {
  if (!map.containsKey('slowdown')) {
    return null;
  }
  final Object? node = map['slowdown'];
  if (node is! int || node < 1) {
    throw FormatException('$path.slowdown: must be a whole number above 0');
  }
  return node;
}

Check _check(
  String name,
  Object? node,
  String path,
  Set<String> worldNames,
  Places places,
) {
  _name(name, path);
  final Map<String, Object?> map = _map(node, path);
  if (map.containsKey('paths')) {
    throw FormatException(
        '$path.paths: replaced by unread:, the files no row reads; remove paths and list them there');
  }
  if (map.containsKey('local')) {
    for (final String key in map.keys) {
      if (key != 'local' && !_proofKeys.contains(key)) {
        throw FormatException(
            '${_join(path, key)}: a local check has no key but local and what it proves');
      }
    }
    final String why = _string(map['local'], '$path.local');
    if (why.trim().isEmpty) {
      throw FormatException('$path.local: is empty');
    }
    return Check(
      name: name,
      local: why,
      group: '',
      title: '',
      timeoutMinutes: 0,
      world: null,
      at: const <String, String>{},
      keys: const <String, String>{},
      notInCheck: null,
      proofs: _proofs(name, map, path),
    );
  }
  _only(map, path, const <String>{
    ..._proofKeys,
    'group',
    'title',
    'timeout_minutes',
    'world',
    'at',
    'keys',
    'not_in_check',
    'inner_limit_seconds',
    'hung',
    'permissions',
    'permissions_why',
    'on_forks',
    'no_virtual_mac',
    'roadmap',
    'virtual_mac_minutes',
    'also_in',
    'only_in',
    'hardware',
  });
  String? world;
  if (map.containsKey('world')) {
    world = _string(map['world'], '$path.world');
    if (!worldNames.contains(world)) {
      throw FormatException('$path.world: there is no world "$world"');
    }
  }
  int? innerLimitSeconds;
  if (map.containsKey('inner_limit_seconds')) {
    innerLimitSeconds = _int(map['inner_limit_seconds'], '$path.inner_limit_seconds');
    if (innerLimitSeconds < 1) {
      throw FormatException('$path.inner_limit_seconds: must be a whole number of seconds above 0');
    }
  }
  String? hung;
  if (map.containsKey('hung')) {
    if (innerLimitSeconds == null) {
      throw FormatException('$path.hung: only a check with inner_limit_seconds has one');
    }
    hung = _name(_string(map['hung'], '$path.hung'), '$path.hung');
  }
  final Map<String, String> at = map.containsKey('at')
      ? _textMap(map['at'], '$path.at')
      : <String, String>{};
  if (at.isNotEmpty && world == null) {
    throw FormatException('$path.at: the check has no world');
  }
  final bool statesPermissions = map.containsKey('permissions');
  final String? permissionsWhy = map.containsKey('permissions_why')
      ? _string(map['permissions_why'], '$path.permissions_why')
      : null;
  if (statesPermissions && (permissionsWhy == null || permissionsWhy.trim().isEmpty)) {
    throw FormatException('$path.permissions_why: a check that states permissions says why it needs each one');
  }
  if (!statesPermissions && permissionsWhy != null) {
    throw FormatException('$path.permissions_why: only a check with permissions has one');
  }
  final Map<String, String> permissions = statesPermissions
      ? _permissions(map['permissions'], '$path.permissions')
      : const <String, String>{};
  final String? noVirtualMac = _noVirtualMac(map, path);
  final List<String> alsoIn = _workflowNames(map, 'also_in', path);
  final List<String> onlyIn = _workflowNames(map, 'only_in', path);
  if (alsoIn.isNotEmpty && onlyIn.isNotEmpty) {
    throw FormatException('$path.only_in: a check has also_in or only_in, not both');
  }
  if ((alsoIn.isNotEmpty || onlyIn.isNotEmpty) && world == null) {
    throw FormatException(
        '$path.${alsoIn.isNotEmpty ? 'also_in' : 'only_in'}: the check has no world, so no rows to write into a workflow');
  }
  final bool onForks =
      map.containsKey('on_forks') ? _flag(map['on_forks'], '$path.on_forks') : false;
  if (map.containsKey('on_forks') && !permissions.values.contains('write')) {
    throw FormatException('$path.on_forks: only a check with a write permission has one');
  }
  return Check(
    name: name,
    local: null,
    group: _safe(_string(_need(map, path, 'group'), '$path.group'), '$path.group',
        templates: false),
    title: _safe(_string(_need(map, path, 'title'), '$path.title'),
        '$path.title',
        templates: false),
    timeoutMinutes: _int(_need(map, path, 'timeout_minutes'), '$path.timeout_minutes'),
    world: world,
    at: at,
    keys: map.containsKey('keys')
        ? _keys(map['keys'], '$path.keys', false)
        : <String, String>{},
    notInCheck:
        map.containsKey('not_in_check') ? _string(map['not_in_check'], '$path.not_in_check') : null,
    proofs: _proofs(name, map, path),
    innerLimitSeconds: innerLimitSeconds,
    hung: hung,
    permissions: permissions,
    permissionsWhy: permissionsWhy,
    onForks: onForks,
    noVirtualMac: noVirtualMac,
    roadmap: _roadmap(map, path),
    virtualMacMinutes: _virtualMacMinutes(map, path),
    alsoIn: alsoIn,
    onlyIn: onlyIn,
    hardware: _hardware(map, path, places),
  );
}

/// The keys of a check that say what it proves.
const Set<String> _proofKeys = <String>{
  'kind',
  'subject',
  'data',
  'write',
  'proves',
};

/// What the check named [name] proves: the entries of its `proves`, or one
/// proof of its own name. A proof with no kind or subject is kept, so that
/// every one is reported at once.
List<Proof> _proofs(String name, Map<String, Object?> map, String path) {
  if (!map.containsKey('proves')) {
    return <Proof>[_proof(name, map, path)];
  }
  for (final String key in _proofKeys) {
    if (key != 'proves' && map.containsKey(key)) {
      throw FormatException(
          '$path.$key: a check has kind and subject or proves, not both');
    }
  }
  final List<Object?> items = _list(map['proves'], '$path.proves');
  final Set<String> seen = <String>{};
  final List<Proof> proofs = <Proof>[];
  for (int i = 0; i < items.length; i++) {
    final String at = '$path.proves[$i]';
    final Map<String, Object?> item = _map(items[i], at);
    _only(item, at, const <String>{'name', 'kind', 'subject', 'data', 'write'});
    final String proofName =
        _name(_string(_need(item, at, 'name'), '$at.name'), '$at.name');
    if (!seen.add(proofName)) {
      throw FormatException('$at.name: "$proofName" is listed twice');
    }
    proofs.add(_proof(proofName, item, at));
  }
  return proofs.isEmpty ? <Proof>[Proof(name)] : proofs;
}

Proof _proof(String name, Map<String, Object?> map, String path) {
  final List<String> data = map.containsKey('data')
      ? _texts(map['data'], '$path.data')
      : <String>[];
  for (final String file in data) {
    if (file.startsWith('/') ||
        file.startsWith('-') ||
        file.split('/').contains('..')) {
      throw FormatException(
          '$path.data: "$file" is not a path inside the repository');
    }
  }
  return Proof(
    name,
    kind: map.containsKey('kind')
        ? _oneOf(ProofKind.values, map['kind'], '$path.kind', 'kind')
        : null,
    subject: map.containsKey('subject')
        ? _oneOf(Subject.values, map['subject'], '$path.subject', 'subject')
        : null,
    data: data,
    write: map.containsKey('write')
        ? _name(_string(map['write'], '$path.write'), '$path.write')
        : null,
  );
}

/// The value of [values] named by [node], a closed list.
T _oneOf<T extends Enum>(List<T> values, Object? node, String at, String what) {
  final String text = _string(node, at);
  for (final T value in values) {
    if (value.name == text) {
      return value;
    }
  }
  throw FormatException(
      '$at: "$text" is not a $what (${values.map((T v) => v.name).join(', ')})');
}

/// Reads a check's `permissions`: a map of a GitHub scope to `read` or `write`.
/// Throws at [at] for a scope GitHub does not have, and for a level other than
/// read or write. `contents` below read is one of those: no level under read
/// is in [permissionLevels].
Map<String, String> _permissions(Object? node, String at) {
  if (node is! Map) {
    throw FormatException('$at: must be a map of a GitHub scope to read or write');
  }
  final Map<String, String> grant = <String, String>{};
  for (final MapEntry<Object?, Object?> entry in node.entries) {
    final Object? scope = entry.key;
    if (scope is! String || !githubScopes.contains(scope)) {
      throw FormatException('$at.$scope: GitHub has no permission "$scope"');
    }
    final Object? level = entry.value;
    if (level is! String || !permissionLevels.contains(level)) {
      throw FormatException('$at.$scope: the level must be read or write, not "$level"');
    }
    grant[scope] = level;
  }
  return grant;
}

World _world(
  String name,
  Object? node,
  Map<String, Check> checks,
  Set<String> rangeNames,
  bool hasDoc,
  Places places,
) {
  final String path = 'worlds.$name';
  _name(name, path);
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{
    'view',
    'factors',
    'never',
    'independent',
    'all_combinations',
    'slowdowns',
    'verdicts',
    'artifacts',
  });

  final List<Check> own = <Check>[
    for (final Check check in checks.values)
      if (check.world == name) check,
  ];
  if (own.isEmpty) {
    throw FormatException('$path: no check names this world');
  }

  final Map<String, Object?> factorsIn =
      _map(_need(map, path, 'factors'), '$path.factors');
  if (factorsIn.isEmpty) {
    throw FormatException('$path.factors: needs at least one factor');
  }
  final List<Factor> factors = <Factor>[
    for (final MapEntry<String, Object?> entry in factorsIn.entries)
      _factor(entry.key, entry.value, '$path.factors.${entry.key}', own, rangeNames, places),
  ];
  for (final Factor factor in factors) {
    _checkRange(factor, factors, '$path.factors.${factor.name}.range');
    _checkListed(factor, factors, '$path.factors.${factor.name}.listed');
    _checkKeys(factor, factors, '$path.factors.${factor.name}');
    if (factor.table?.walks != null && factor != factors.last) {
      throw FormatException(
          '$path.factors.${factor.name}.walk_by: a walking factor must be the last, the `*` cell walks it');
    }
    if (factor.staged && factor != factors.last) {
      throw FormatException(
          '$path.factors.${factor.name}.staged: a staged factor must be the last, the `*` cell stages it');
    }
  }
  final int checkFactors =
      factors.where((Factor f) => f.from == FactorSource.check).length;
  if (checkFactors != 1) {
    throw FormatException(
        '$path.factors: needs exactly one factor with from: check, has $checkFactors');
  }
  final Set<String> names = <String>{for (final Factor f in factors) f.name};
  final Map<String, Set<String>> valuesOf = <String, Set<String>>{
    for (final Factor f in factors) f.name: f.valueNames.toSet(),
  };

  final List<Never> never = <Never>[];
  if (map.containsKey('never')) {
    final List<Object?> items = _list(map['never'], '$path.never');
    for (int i = 0; i < items.length; i++) {
      final String at = '$path.never[$i]';
      final Map<String, Object?> item = _map(items[i], at);
      _only(item, at, const <String>{'at', 'why'});
      never.add(Never(
        _region(_need(item, at, 'at'), '$at.at', valuesOf),
        _why(item, at),
      ));
    }
  }
  final String checkFactor =
      factors.firstWhere((Factor f) => f.from == FactorSource.check).name;
  for (final Check check in own) {
    never.addAll(_narrowing(check, checkFactor, valuesOf));
  }

  final List<Independent> independent = <Independent>[];
  if (map.containsKey('independent')) {
    final List<Object?> items = _list(map['independent'], '$path.independent');
    for (int i = 0; i < items.length; i++) {
      final String at = '$path.independent[$i]';
      final Map<String, Object?> item = _map(items[i], at);
      _only(item, at, const <String>{'factors', 'why'});
      final List<Object?> pair = _list(_need(item, at, 'factors'), '$at.factors');
      final Set<String> picked = <String>{
        for (int j = 0; j < pair.length; j++)
          _factorName(pair[j], '$at.factors[$j]', names),
      };
      if (pair.length != 2 || picked.length != 2) {
        throw FormatException('$at.factors: needs exactly two distinct factors');
      }
      independent.add(Independent(picked, _why(item, at)));
    }
  }

  final List<Set<String>> allCombinations = <Set<String>>[];
  if (map.containsKey('all_combinations')) {
    final List<Object?> items =
        _list(map['all_combinations'], '$path.all_combinations');
    for (int i = 0; i < items.length; i++) {
      final String at = '$path.all_combinations[$i]';
      final List<Object?> group = _list(items[i], at);
      if (group.isEmpty) {
        throw FormatException('$at: needs at least one factor');
      }
      allCombinations.add(<String>{
        for (int j = 0; j < group.length; j++)
          _factorName(group[j], '$at[$j]', names),
      });
    }
  }

  final List<SlowdownRule> slowdowns = <SlowdownRule>[];
  if (map.containsKey('slowdowns')) {
    final List<Object?> items = _list(map['slowdowns'], '$path.slowdowns');
    for (int i = 0; i < items.length; i++) {
      final String here = '$path.slowdowns[$i]';
      final Map<String, Object?> item = _map(items[i], here);
      _only(item, here, const <String>{'at', 'slowdown'});
      final Region ruleAt = _region(_need(item, here, 'at'), '$here.at', valuesOf);
      final int? slowdown = _slow(item, here);
      if (slowdown == null) {
        throw FormatException('${_join(here, 'slowdown')}: is missing');
      }
      slowdowns.add(SlowdownRule(ruleAt, slowdown));
    }
  }

  final List<Rule> rules = <Rule>[];
  if (map.containsKey('verdicts')) {
    final List<Object?> items = _list(map['verdicts'], '$path.verdicts');
    for (int i = 0; i < items.length; i++) {
      rules.add(_rule(items[i], '$path.verdicts[$i]', valuesOf));
    }
  }

  final List<String> view = _view(map, path, factors, hasDoc);

  final ArtifactSource? artifacts = map.containsKey('artifacts')
      ? _artifacts(
          map['artifacts'],
          '$path.artifacts',
          <String>{for (final Factor factor in factors) factor.name},
        )
      : null;

  return World(name, factors, never, independent, allCombinations, rules, view,
      artifacts: artifacts, slowdowns: slowdowns);
}

/// The table of a world's shipped files: a file, the column that names each
/// file, and the column each factor reads from.
ArtifactSource _artifacts(Object? node, String path, Set<String> factorNames) {
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{'file', 'value', 'at'});
  final String file = _string(_need(map, path, 'file'), '$path.file');
  final String value = _string(_need(map, path, 'value'), '$path.value');
  final Map<String, Object?> at = _map(_need(map, path, 'at'), '$path.at');
  final Map<String, String> columns = <String, String>{};
  for (final MapEntry<String, Object?> entry in at.entries) {
    if (!factorNames.contains(entry.key)) {
      throw FormatException('$path.at.${entry.key}: the world has no such factor');
    }
    columns[entry.key] = _string(entry.value, '$path.at.${entry.key}');
  }
  return ArtifactSource(file, value, columns);
}

/// The factors that title the rows of the world's grids: the listed `view`,
/// else the factors that come from the runner, in factor order.
List<String> _view(
  Map<String, Object?> map,
  String path,
  List<Factor> factors,
  bool hasDoc,
) {
  final String at = '$path.view';
  if (!map.containsKey('view')) {
    final List<String> runner = <String>[
      for (final Factor f in factors)
        if (f.from == FactorSource.runner) f.name,
    ];
    if (runner.isEmpty && hasDoc) {
      throw FormatException(
          '$at: is missing, and the world has no factor that comes from the runner');
    }
    return runner;
  }
  final List<Object?> items = _list(map['view'], at);
  if (items.isEmpty) {
    throw FormatException('$at: needs at least one factor');
  }
  final List<String> view = <String>[];
  for (int i = 0; i < items.length; i++) {
    final String name = _text(items[i], '$at[$i]');
    final List<Factor> found = <Factor>[
      for (final Factor f in factors)
        if (f.name == name) f,
    ];
    if (found.isEmpty) {
      throw FormatException('$at[$i]: the world has no factor "$name"');
    }
    if (found.first.from == FactorSource.check) {
      throw FormatException('$at[$i]: "$name" is the factor that comes from the check');
    }
    if (view.contains(name)) {
      throw FormatException('$at[$i]: "$name" is listed twice');
    }
    view.add(name);
  }
  return view;
}

/// The never rules that remove the cells of [check] outside its `at`: one per
/// factor, since a cell lacks the `at` when any one factor differs.
List<Never> _narrowing(
  Check check,
  String checkFactor,
  Map<String, Set<String>> valuesOf,
) {
  final String path = 'checks.${check.name}.at';
  final String why = '${check.name} runs only at '
      '${check.at.entries.map((MapEntry<String, String> e) => '${e.key}=${e.value}').join(', ')}';
  final List<Never> out = <Never>[];
  for (final MapEntry<String, String> entry in check.at.entries) {
    final Set<String>? allowed = valuesOf[entry.key];
    if (allowed == null) {
      throw FormatException('$path.${entry.key}: the world has no such factor');
    }
    if (!allowed.contains(entry.value)) {
      throw FormatException(
          '$path.${entry.key}: "${entry.value}" is not a value of the factor');
    }
    final Set<String> others = allowed.difference(<String>{entry.value});
    if (others.isNotEmpty) {
      out.add(Never(
        Region(<String, Set<String>>{
          checkFactor: <String>{check.name},
          entry.key: others,
        }),
        why,
        derived: true,
      ));
    }
  }
  return out;
}

Factor _factor(
  String name,
  Object? node,
  String path,
  List<Check> own,
  Set<String> rangeNames,
  Places places,
) {
  _name(name, path);
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{
    'values',
    'values_from',
    'from',
    'arg',
    'range',
    'listed',
    'bases',
    'title_base',
    'staged',
  });
  FactorRange? range;
  if (map.containsKey('range')) {
    range = _factorRange(map['range'], '$path.range', rangeNames);
  }
  FactorRange? listed;
  if (map.containsKey('listed')) {
    if (map['listed'] is! YamlMap) {
      throw FormatException('$path.listed: must be a map with by and of');
    }
    listed = _factorRange(map['listed'], '$path.listed', rangeNames);
  }
  if (map.containsKey('from') && map.containsKey('arg')) {
    throw FormatException('$path.arg: a factor has either from or arg');
  }
  FactorSource source = FactorSource.free;
  if (map.containsKey('from')) {
    final String from = _string(map['from'], '$path.from');
    if (from == 'check') {
      source = FactorSource.check;
    } else if (from == 'runner') {
      source = FactorSource.runner;
    } else {
      throw FormatException('$path.from: must be "check" or "runner", got "$from"');
    }
  }
  String? arg;
  if (map.containsKey('arg')) {
    arg = _string(map['arg'], '$path.arg');
    if (arg.trim().isEmpty) {
      throw FormatException('$path.arg: is empty');
    }
    _name(arg, '$path.arg');
  }
  final bool titleBase =
      map.containsKey('title_base') ? _flag(map['title_base'], '$path.title_base') : false;
  if (titleBase && source != FactorSource.free) {
    throw FormatException('$path.title_base: only a factor the row chooses has a title_base');
  }
  final bool staged =
      map.containsKey('staged') ? _flag(map['staged'], '$path.staged') : false;
  if (staged && source != FactorSource.free) {
    throw FormatException('$path.staged: only a factor the row chooses stages');
  }
  if (staged && arg == null) {
    throw FormatException(
        '$path.arg: is missing, a stage hands each value to the check through the factor\'s own arg');
  }
  if (map.containsKey('values_from')) {
    if (source == FactorSource.check) {
      throw FormatException('$path.values_from: a from: check factor takes its values from the checks');
    }
    if (source == FactorSource.runner) {
      throw FormatException('$path.values_from: only a factor the row chooses reads a table');
    }
    if (map.containsKey('values')) {
      throw FormatException('$path.values_from: a factor has values or values_from, not both');
    }
    Set<String> bases = const <String>{};
    if (map.containsKey('bases')) {
      final List<String> listed = _texts(map['bases'], '$path.bases');
      bases = listed.toSet();
      if (bases.length != listed.length) {
        throw FormatException('$path.bases: has a duplicate value');
      }
    }
    final TableSource table = _tableSource(map['values_from'], '$path.values_from');
    if (staged) {
      throw FormatException(table.walks != null
          ? '$path.staged: a factor walks or stages, not both'
          : '$path.staged: a staged factor lists its values, it reads no table');
    }
    if (table.walks != null && arg == null) {
      throw FormatException(
          '$path.arg: is missing, a walk hands its values to the check through the factor\'s own arg');
    }
    return Factor(
      name,
      <FactorValue>[],
      source,
      arg,
      range: range,
      listed: listed,
      bases: bases,
      titleBase: titleBase,
      table: table,
    );
  }

  if (source == FactorSource.check) {
    if (map.containsKey('values')) {
      throw FormatException('$path.values: a from: check factor takes its values from the checks');
    }
    if (map.containsKey('range')) {
      throw FormatException('$path.range: a from: check factor has no range');
    }
    if (map.containsKey('listed')) {
      throw FormatException('$path.listed: a from: check factor has no listed');
    }
    if (map.containsKey('bases')) {
      throw FormatException('$path.bases: a from: check factor has no bases');
    }
    return Factor(
      name,
      <FactorValue>[
        for (final Check c in own)
          FactorValue(c.name, c.name, const <String, String>{}),
      ],
      source,
      null,
      range: range,
    );
  }

  final Object? raw = _need(map, path, 'values');
  final List<FactorValue> values = <FactorValue>[];
  if (raw is YamlMap) {
    final Map<String, Object?> items = _map(raw, '$path.values');
    for (final MapEntry<String, Object?> entry in items.entries) {
      final String at = '$path.values.${entry.key}';
      final Map<String, Object?> info = _map(entry.value, at);
      _only(info, at, const <String>{'title', 'keys', 'slowdown', 'hardware'});
      _name(entry.key, at);
      final int? slowdown = _slow(info, at);
      final Hardware? hardware = _hardware(info, at, places, claim: source == FactorSource.runner);
      final String title = info.containsKey('title')
          ? _safe(_string(info['title'], '$at.title'), '$at.title',
              templates: range != null)
          : entry.key;
      final Object? stated = info['keys'];
      if (_isChosen(stated)) {
        final String keysAt = '$at.keys';
        final Map<String, Object?> chosen = _map(stated, keysAt);
        final Map<String, Object?> ofIn = _map(chosen['of'], '$keysAt.of');
        values.add(FactorValue(
          entry.key,
          title,
          const <String, String>{},
          keysBy: _string(chosen['by'], '$keysAt.by'),
          keysOf: <String, Map<String, String>>{
            for (final MapEntry<String, Object?> of in ofIn.entries)
              of.key: _keys(
                  of.value, '$keysAt.of.${of.key}', range != null),
          },
          slowdown: slowdown,
          hardware: hardware,
        ));
      } else {
        values.add(FactorValue(
          entry.key,
          title,
          info.containsKey('keys')
              ? _keys(stated, '$at.keys', range != null)
              : const <String, String>{},
          slowdown: slowdown,
          hardware: hardware,
        ));
      }
    }
  } else {
    final List<String> names = _texts(raw, '$path.values');
    for (int i = 0; i < names.length; i++) {
      final String value = _name(names[i], '$path.values[$i]');
      values.add(FactorValue(value, value, const <String, String>{}));
    }
  }
  if (values.isEmpty) {
    throw FormatException('$path.values: needs at least one value');
  }
  if (values.map((FactorValue v) => v.name).toSet().length != values.length) {
    throw FormatException('$path.values: has a duplicate value');
  }
  Set<String> bases = const <String>{};
  if (map.containsKey('bases')) {
    if (source != FactorSource.free) {
      throw FormatException('$path.bases: only a factor the row chooses has bases');
    }
    final List<String> listed = _texts(map['bases'], '$path.bases');
    bases = listed.toSet();
    if (bases.length != listed.length) {
      throw FormatException('$path.bases: has a duplicate value');
    }
    for (final String base in listed) {
      if (!values.any((FactorValue v) => v.name == base)) {
        throw FormatException('$path.bases: "$base" is not a value of the factor');
      }
    }
    if (!bases.contains(values.first.name)) {
      throw FormatException(
          '$path.bases: must hold the first value, "${values.first.name}"');
    }
  }
  return Factor(name, values, source, arg,
      range: range,
      listed: listed,
      bases: bases,
      titleBase: titleBase,
      staged: staged);
}

/// Whether [node] is a keys map chosen by another factor: exactly the
/// keys `by` and `of`, `of` being a map. No row key is called `by` or `of`.
bool _isChosen(Object? node) =>
    node is YamlMap &&
    node.length == 2 &&
    node.containsKey('by') &&
    node['of'] is YamlMap;

/// Throws unless the `by` of every value's chosen keys in [factor] is
/// another factor of the world, not the check factor, and its `of` names
/// exactly that factor's values.
void _checkKeys(Factor factor, List<Factor> factors, String path) {
  for (final FactorValue value in factor.values) {
    final String? by = value.keysBy;
    if (by == null) {
      continue;
    }
    final String at = '$path.values.${value.name}.keys';
    final List<Factor> found = <Factor>[
      for (final Factor f in factors)
        if (f.name == by && f != factor) f,
    ];
    if (found.isEmpty) {
      throw FormatException('$at.by: the world has no other factor "$by"');
    }
    if (found.first.from == FactorSource.check) {
      throw FormatException('$at.by: may not be the from: check factor "$by"');
    }
    final Set<String> values = found.first.valueNames.toSet();
    final Set<String> named = value.keysOf.keys.toSet();
    if (values.length != named.length || !values.containsAll(named)) {
      throw FormatException('$at.of: must name exactly the values of "$by"');
    }
  }
}

FactorRange _factorRange(Object? node, String path, Set<String> rangeNames) {
  if (node is String) {
    return FactorRange.named(_known(node, rangeNames, path));
  }
  if (node is! YamlMap) {
    throw FormatException('$path: must be a range name or a map with by and of');
  }
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{'by', 'of'});
  final String by = _string(_need(map, path, 'by'), '$path.by');
  final Map<String, Object?> ofIn = _map(_need(map, path, 'of'), '$path.of');
  final Map<String, String> of = <String, String>{};
  for (final MapEntry<String, Object?> entry in ofIn.entries) {
    of[entry.key] = _known(
        _string(entry.value, '$path.of.${entry.key}'), rangeNames, '$path.of.${entry.key}');
  }
  return FactorRange.chosen(by, of);
}

/// Throws unless the `by` of [factor]'s range is another factor of the world
/// and its `of` names exactly that factor's values.
void _checkRange(Factor factor, List<Factor> factors, String path) {
  final String? by = factor.range?.by;
  if (by == null) {
    return;
  }
  final List<Factor> found = <Factor>[
    for (final Factor f in factors)
      if (f.name == by && f != factor) f,
  ];
  if (found.isEmpty) {
    throw FormatException('$path.by: the world has no other factor "$by"');
  }
  final Set<String> values = found.first.valueNames.toSet();
  final Set<String> named = factor.range!.of.keys.toSet();
  if (values.length != named.length || !values.containsAll(named)) {
    throw FormatException('$path.of: must name exactly the values of "$by"');
  }
}

/// Throws unless the `by` of [factor]'s `listed` is another factor of the
/// world and each of its `of` keys is one of that factor's values. Unlike a
/// range, the keys need not be every value: a value no card names has none.
void _checkListed(Factor factor, List<Factor> factors, String path) {
  final FactorRange? listed = factor.listed;
  final String? by = listed?.by;
  if (listed == null || by == null) {
    return;
  }
  final List<Factor> found = <Factor>[
    for (final Factor f in factors)
      if (f.name == by && f != factor) f,
  ];
  if (found.isEmpty) {
    throw FormatException('$path.by: the world has no other factor "$by"');
  }
  final Set<String> values = found.first.valueNames.toSet();
  for (final String value in listed.of.keys) {
    if (!values.contains(value)) {
      throw FormatException('$path.of: "$value" is not a value of "$by"');
    }
  }
}

/// Throws unless every range a factor's `listed` names is a `flutter:` card,
/// the only kind of range whose architectures a card lists.
void _checkListedCards(List<World> worlds, Map<String, RangeSource> ranges) {
  for (final World world in worlds) {
    for (final Factor factor in world.factors) {
      final FactorRange? listed = factor.listed;
      if (listed == null) {
        continue;
      }
      for (final MapEntry<String, String> entry in listed.of.entries) {
        if (ranges[entry.value]?.flutter == null) {
          throw FormatException(
              'worlds.${world.name}.factors.${factor.name}.listed.of.${entry.key}: "${entry.value}" is not a range of a flutter: card');
        }
      }
    }
  }
}

Rule _rule(Object? node, String path, Map<String, Set<String>> valuesOf) {
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{'at', 'verdict', 'why', 'rests_on', 'roadmap'});
  final Region at = _region(_need(map, path, 'at'), '$path.at', valuesOf);

  final String verdictName = _string(_need(map, path, 'verdict'), '$path.verdict');
  Verdict? verdict;
  for (final Verdict candidate in Verdict.values) {
    if (candidate.name == verdictName) {
      verdict = candidate;
    }
  }
  if (verdict == null) {
    throw FormatException('$path.verdict: "$verdictName" is not a verdict');
  }
  if (verdict == Verdict.tested || verdict == Verdict.covered) {
    throw FormatException('$path.verdict: "$verdictName" is computed, not written');
  }
  final String why = _why(map, path);

  final Map<String, String> restsOn = <String, String>{};
  if (map.containsKey('rests_on')) {
    final Region region = _region(map['rests_on'], '$path.rests_on', valuesOf);
    for (final MapEntry<String, Set<String>> entry in region.at.entries) {
      if (entry.value.length != 1) {
        throw FormatException('$path.rests_on.${entry.key}: needs exactly one value');
      }
      restsOn[entry.key] = entry.value.first;
    }
  }

  String? roadmap;
  if (map.containsKey('roadmap')) {
    roadmap = _string(map['roadmap'], '$path.roadmap');
    if (roadmap.isEmpty) {
      throw FormatException('$path.roadmap: is empty');
    }
  }
  if (verdict == Verdict.todo && roadmap == null) {
    throw FormatException('$path.roadmap: a todo verdict needs one');
  }
  if (verdict != Verdict.todo && roadmap != null) {
    throw FormatException('$path.roadmap: only a todo rule has a roadmap line');
  }
  return Rule(at, verdict, why, restsOn, roadmap);
}

Region _region(Object? node, String path, Map<String, Set<String>> valuesOf) {
  final Map<String, Object?> map = _map(node, path);
  final Map<String, Set<String>> at = <String, Set<String>>{};
  for (final MapEntry<String, Object?> entry in map.entries) {
    final String here = '$path.${entry.key}';
    final Set<String>? allowed = valuesOf[entry.key];
    if (allowed == null) {
      throw FormatException('$here: the world has no such factor');
    }
    final Object? value = entry.value;
    final List<String> picked = <String>[];
    if (value is YamlList) {
      for (int i = 0; i < value.length; i++) {
        picked.add(_text(value[i], '$here[$i]'));
      }
    } else {
      picked.add(_text(value, here));
    }
    for (final String item in picked) {
      if (!allowed.contains(item)) {
        throw FormatException('$here: "$item" is not a value of the factor');
      }
    }
    at[entry.key] = picked.toSet();
  }
  return Region(at);
}

String _factorName(Object? node, String path, Set<String> names) {
  final String name = _text(node, path);
  if (!names.contains(name)) {
    throw FormatException('$path: the world has no factor "$name"');
  }
  return name;
}

String _why(Map<String, Object?> map, String path) {
  final String why = _string(_need(map, path, 'why'), '$path.why');
  if (why.trim().isEmpty) {
    throw FormatException('$path.why: is empty');
  }
  return why;
}

Object? _need(Map<String, Object?> map, String path, String key) {
  if (!map.containsKey(key)) {
    throw FormatException('${_join(path, key)}: is missing');
  }
  return map[key];
}

void _only(Map<String, Object?> map, String path, Set<String> allowed) {
  for (final String key in map.keys) {
    if (!allowed.contains(key)) {
      throw FormatException('${_join(path, key)}: is not a known key');
    }
  }
}

String _join(String path, String key) => path.isEmpty ? key : '$path.$key';

Map<String, Object?> _map(Object? node, String path) {
  if (node is! YamlMap) {
    throw FormatException('${path.isEmpty ? 'document' : path}: must be a map');
  }
  final Map<String, Object?> out = <String, Object?>{};
  for (final MapEntry<Object?, Object?> entry in node.entries) {
    final Object? key = entry.key;
    if (key is! String) {
      throw FormatException('$path: has a key that is not text');
    }
    out[key] = entry.value;
  }
  return out;
}

List<Object?> _list(Object? node, String path) {
  if (node is! YamlList) {
    throw FormatException('$path: must be a list');
  }
  return node.toList();
}

String _string(Object? node, String path) {
  if (node is! String) {
    throw FormatException('$path: must be text');
  }
  return node;
}

int _int(Object? node, String path) {
  if (node is! int) {
    throw FormatException('$path: must be a whole number');
  }
  return node;
}

bool _flag(Object? node, String path) {
  if (node is! bool) {
    throw FormatException('$path: must be true or false');
  }
  return node;
}

/// Reads a factor's `values_from` map: the file, the value column, the title
/// text, the class column, the row key texts and the walk keys. The tool
/// names no column and knows no file meaning; the model maps them, and each
/// column and `{column}` placeholder is checked against the table when it is
/// read. A factor that walks names the column whose distinct values are its
/// walks, and a `walk_title` text whose every placeholder is that column.
TableSource _tableSource(Object? node, String path) {
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{
    'file',
    'value',
    'title',
    'class',
    'keys',
    'walk_by',
    'walk_title',
    'each',
    'walk_why',
    'walk_limits',
  });
  final String file = _string(_need(map, path, 'file'), '$path.file');
  if (file.trim().isEmpty || _hasControl(file) || file != file.trim()) {
    throw FormatException('$path.file: must be a file name');
  }
  final WalkLimits? walkLimits = map.containsKey('walk_limits')
      ? _walkLimits(map['walk_limits'], '$path.walk_limits')
      : null;
  if (walkLimits != null && !map.containsKey('walk_by')) {
    throw FormatException('$path.walk_limits: only a walking factor has one');
  }
  final String? walks = map.containsKey('walk_by')
      ? _name(_string(map['walk_by'], '$path.walk_by'), '$path.walk_by')
      : null;
  final String? walkTitle = map.containsKey('walk_title')
      ? _string(map['walk_title'], '$path.walk_title')
      : null;
  final String? each =
      map.containsKey('each') ? _reason(map['each'], '$path.each') : null;
  final String? walkWhy = map.containsKey('walk_why')
      ? _reason(map['walk_why'], '$path.walk_why')
      : null;
  if (walks == null) {
    if (walkTitle != null) {
      throw FormatException('$path.walk_title: only a walking factor has one');
    }
    if (walkWhy != null) {
      throw FormatException('$path.walk_why: only a walking factor has one');
    }
  } else {
    if (walkTitle == null) {
      throw FormatException(
          '$path.walk_title: is missing, a walk names its row');
    }
    if (!map.containsKey('title')) {
      throw FormatException(
          '$path.title: is missing, a walking table names the row of its first and last value');
    }
    if (each != null) {
      throw FormatException(
          '$path.each: a factor walks or lists each, not both');
    }
    _checkWalkLabel(walkTitle, walks, '$path.walk_title');
  }
  return TableSource(
    file,
    _name(_string(_need(map, path, 'value'), '$path.value'), '$path.value'),
    title: map.containsKey('title') ? _string(map['title'], '$path.title') : null,
    classColumn: map.containsKey('class')
        ? _name(_string(map['class'], '$path.class'), '$path.class')
        : null,
    keys: map.containsKey('keys')
        ? _tableKeys(map['keys'], '$path.keys')
        : const <String, String>{},
    walks: walks,
    walkTitle: walkTitle,
    each: each,
    walkWhy: walkWhy,
    walkLimits: walkLimits,
  );
}

/// Reads a walking factor's `walk_limits`: the script that declares the
/// limits and the names of the limit variables one value runs under.
WalkLimits _walkLimits(Object? node, String path) {
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{'file', 'each'});
  final String file = _string(_need(map, path, 'file'), '$path.file');
  if (file.trim().isEmpty || _hasControl(file) || file != file.trim()) {
    throw FormatException('$path.file: must be a file name');
  }
  final List<String> each = _texts(_need(map, path, 'each'), '$path.each');
  if (each.isEmpty) {
    throw FormatException('$path.each: is empty');
  }
  for (int i = 0; i < each.length; i++) {
    _name(each[i], '$path.each[$i]');
  }
  return WalkLimits(file, each);
}

/// The `keys` of a `values_from`: a name to a text holding table
/// `{column}` placeholders (and range templates), checked when the table is
/// read rather than as safe text here.
Map<String, String> _tableKeys(Object? node, String path) {
  final Map<String, String> map = _textMap(node, path);
  for (final String key in map.keys) {
    _name(key, '$path.$key');
  }
  return map;
}

/// [node] as a written reason: one line that is not empty and holds no `"`,
/// no `\` and no control character.
String _reason(Object? node, String path) {
  final String text = _string(node, path);
  if (text.trim().isEmpty ||
      text != text.trim() ||
      _hasControl(text) ||
      text.contains('"') ||
      text.contains(r'\')) {
    throw FormatException(
        '$path: must be one line without a ", a \\ or a control character');
  }
  return text;
}

/// Throws unless [title] fills the walk column [walks] as `{$walks}` and is
/// otherwise safe text: a walk's title goes into the generated rows.
void _checkWalkLabel(String title, String walks, String at) {
  final String rest = title.replaceAll('{$walks}', '');
  if (rest == title) {
    throw FormatException('$at: must fill the walk column as "{$walks}"');
  }
  _safe(rest, at, templates: false);
}

/// A scalar read as its text, so `3.11` and `true` can be factor values.
String _text(Object? node, String path) {
  if (node is String || node is num || node is bool) {
    return node.toString();
  }
  throw FormatException('$path: must be a single value');
}

List<String> _texts(Object? node, String path) {
  final List<Object?> items = _list(node, path);
  return <String>[
    for (int i = 0; i < items.length; i++) _text(items[i], '$path[$i]'),
  ];
}

/// row keys and texts; the texts may hold templates when [templates].
Map<String, String> _keys(Object? node, String path, bool templates) {
  final Map<String, String> map = _textMap(node, path);
  for (final MapEntry<String, String> entry in map.entries) {
    final String at = '$path.${entry.key}';
    _name(entry.key, at);
    _safe(entry.value, at, templates: templates);
  }
  return map;
}

Map<String, String> _textMap(Object? node, String path) {
  final Map<String, Object?> map = _map(node, path);
  return <String, String>{
    for (final MapEntry<String, Object?> entry in map.entries)
      entry.key: _text(entry.value, '$path.${entry.key}'),
  };
}
