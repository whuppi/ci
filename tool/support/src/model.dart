/// Reads a support model from its YAML text.
library;

import 'package:yaml/yaml.dart';

import 'types.dart';

/// Parses [yamlText] into a [Model].
///
/// Throws a [FormatException] whose message starts with the path of the
/// offending key, such as `worlds.web.factors.browser.from: ...`.
Model parseModel(String yamlText) {
  final Object? root = _load(yamlText);
  final Map<String, Object?> top = _map(root, '');
  _only(top, '', const <String>{
    'roadmap',
    'generated',
    'runners',
    'paths',
    'checks',
    'worlds',
    'rows',
  });

  final Map<String, Runner> runners = <String, Runner>{};
  final Map<String, Object?> runnersIn =
      _map(_need(top, '', 'runners'), 'runners');
  for (final MapEntry<String, Object?> entry in runnersIn.entries) {
    runners[entry.key] = _runner(entry.value, 'runners.${entry.key}');
  }

  final Map<String, List<String>> paths = <String, List<String>>{};
  if (top.containsKey('paths')) {
    final Map<String, Object?> pathsIn = _map(top['paths'], 'paths');
    for (final MapEntry<String, Object?> entry in pathsIn.entries) {
      paths[entry.key] = _texts(entry.value, 'paths.${entry.key}');
    }
  }

  final Map<String, Object?> worldsIn = _map(_need(top, '', 'worlds'), 'worlds');
  final Map<String, Object?> checksIn = _map(_need(top, '', 'checks'), 'checks');
  final Map<String, Check> checks = <String, Check>{
    for (final MapEntry<String, Object?> entry in checksIn.entries)
      entry.key: _check(
        entry.key,
        entry.value,
        'checks.${entry.key}',
        worldsIn.keys.toSet(),
        paths.keys.toSet(),
      ),
  };

  final List<World> worlds = <World>[
    for (final MapEntry<String, Object?> entry in worldsIn.entries)
      _world(entry.key, entry.value, checks),
  ];

  final List<RowSpec> rows = <RowSpec>[];
  if (top.containsKey('rows')) {
    final List<Object?> items = _list(top['rows'], 'rows');
    for (int i = 0; i < items.length; i++) {
      final String at = 'rows[$i]';
      final Map<String, Object?> item = _map(items[i], at);
      _only(item, at, const <String>{'cell', 'runner', 'timeout'});
      rows.add(RowSpec(
        _string(_need(item, at, 'cell'), '$at.cell'),
        _string(_need(item, at, 'runner'), '$at.runner'),
        _int(_need(item, at, 'timeout'), '$at.timeout'),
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
  return Model(runners, paths, checks, worlds, rows, roadmap, generated);
}

Object? _load(String yamlText) {
  try {
    return loadYaml(yamlText);
  } on YamlException catch (error) {
    throw FormatException('yaml: ${error.message}');
  }
}

Runner _runner(Object? node, String path) {
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{'label', 'at'});
  return Runner(
    _string(_need(map, path, 'label'), '$path.label'),
    _textMap(_need(map, path, 'at'), '$path.at'),
  );
}

Check _check(
  String name,
  Object? node,
  String path,
  Set<String> worldNames,
  Set<String> pathNames,
) {
  final Map<String, Object?> map = _map(node, path);
  if (map.containsKey('local')) {
    for (final String key in map.keys) {
      if (key != 'local') {
        throw FormatException('${_join(path, key)}: a local check has no other key');
      }
    }
    final String why = _string(map['local'], '$path.local');
    if (why.trim().isEmpty) {
      throw FormatException('$path.local: is empty');
    }
    return Check(
      name: name,
      local: why,
      kind: '',
      label: '',
      timeout: 0,
      world: null,
      at: const <String, String>{},
      paths: const <String>[],
      capabilities: const <String, String>{},
      inCheck: null,
    );
  }
  _only(map, path, const <String>{
    'kind',
    'label',
    'timeout',
    'world',
    'at',
    'paths',
    'capabilities',
    'in_check',
  });
  String? world;
  if (map.containsKey('world')) {
    world = _string(map['world'], '$path.world');
    if (!worldNames.contains(world)) {
      throw FormatException('$path.world: there is no world "$world"');
    }
  }
  final Map<String, String> at = map.containsKey('at')
      ? _textMap(map['at'], '$path.at')
      : <String, String>{};
  if (at.isNotEmpty && world == null) {
    throw FormatException('$path.at: the check has no world');
  }
  final List<String> paths = map.containsKey('paths')
      ? _texts(map['paths'], '$path.paths')
      : <String>[];
  for (int i = 0; i < paths.length; i++) {
    if (!pathNames.contains(paths[i])) {
      throw FormatException('$path.paths[$i]: there is no path set "${paths[i]}"');
    }
  }
  return Check(
    name: name,
    local: null,
    kind: _string(_need(map, path, 'kind'), '$path.kind'),
    label: _string(_need(map, path, 'label'), '$path.label'),
    timeout: _int(_need(map, path, 'timeout'), '$path.timeout'),
    world: world,
    at: at,
    paths: paths,
    capabilities: map.containsKey('capabilities')
        ? _textMap(map['capabilities'], '$path.capabilities')
        : <String, String>{},
    inCheck:
        map.containsKey('in_check') ? _string(map['in_check'], '$path.in_check') : null,
  );
}

World _world(String name, Object? node, Map<String, Check> checks) {
  final String path = 'worlds.$name';
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{
    'factors',
    'never',
    'independent',
    'all_combinations',
    'verdicts',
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
      _factor(entry.key, entry.value, '$path.factors.${entry.key}', own),
  ];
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

  final List<Rule> rules = <Rule>[];
  if (map.containsKey('verdicts')) {
    final List<Object?> items = _list(map['verdicts'], '$path.verdicts');
    for (int i = 0; i < items.length; i++) {
      rules.add(_rule(items[i], '$path.verdicts[$i]', valuesOf));
    }
  }

  return World(name, factors, never, independent, allCombinations, rules);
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
      ));
    }
  }
  return out;
}

Factor _factor(String name, Object? node, String path, List<Check> own) {
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{'values', 'from', 'arg'});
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
  }

  if (source == FactorSource.check) {
    if (map.containsKey('values')) {
      throw FormatException('$path.values: a from: check factor takes its values from the checks');
    }
    return Factor(
      name,
      <FactorValue>[
        for (final Check c in own)
          FactorValue(c.name, c.name, const <String, String>{}),
      ],
      source,
      null,
    );
  }

  final Object? raw = _need(map, path, 'values');
  final List<FactorValue> values = <FactorValue>[];
  if (raw is YamlMap) {
    final Map<String, Object?> items = _map(raw, '$path.values');
    for (final MapEntry<String, Object?> entry in items.entries) {
      final String at = '$path.values.${entry.key}';
      final Map<String, Object?> info = _map(entry.value, at);
      _only(info, at, const <String>{'label', 'capabilities'});
      values.add(FactorValue(
        entry.key,
        info.containsKey('label') ? _string(info['label'], '$at.label') : entry.key,
        info.containsKey('capabilities')
            ? _textMap(info['capabilities'], '$at.capabilities')
            : const <String, String>{},
      ));
    }
  } else {
    for (final String value in _texts(raw, '$path.values')) {
      values.add(FactorValue(value, value, const <String, String>{}));
    }
  }
  if (values.isEmpty) {
    throw FormatException('$path.values: needs at least one value');
  }
  if (values.map((FactorValue v) => v.name).toSet().length != values.length) {
    throw FormatException('$path.values: has a duplicate value');
  }
  return Factor(name, values, source, arg);
}

Rule _rule(Object? node, String path, Map<String, Set<String>> valuesOf) {
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{'at', 'proof', 'why', 'by', 'roadmap'});
  final Region at = _region(_need(map, path, 'at'), '$path.at', valuesOf);

  final String proofName = _string(_need(map, path, 'proof'), '$path.proof');
  Proof? proof;
  for (final Proof candidate in Proof.values) {
    if (candidate.name == proofName) {
      proof = candidate;
    }
  }
  if (proof == null) {
    throw FormatException('$path.proof: "$proofName" is not a proof');
  }
  if (proof == Proof.run || proof == Proof.covered) {
    throw FormatException('$path.proof: "$proofName" is computed, not written');
  }
  final String why = _why(map, path);

  final Map<String, String> by = <String, String>{};
  if (map.containsKey('by')) {
    final Region region = _region(map['by'], '$path.by', valuesOf);
    for (final MapEntry<String, Set<String>> entry in region.at.entries) {
      if (entry.value.length != 1) {
        throw FormatException('$path.by.${entry.key}: needs exactly one value');
      }
      by[entry.key] = entry.value.first;
    }
  }

  String? roadmap;
  if (map.containsKey('roadmap')) {
    roadmap = _string(map['roadmap'], '$path.roadmap');
    if (roadmap.isEmpty) {
      throw FormatException('$path.roadmap: is empty');
    }
  }
  if (proof == Proof.todo && roadmap == null) {
    throw FormatException('$path.roadmap: a todo verdict needs one');
  }
  return Rule(at, proof, why, by, roadmap);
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

Map<String, String> _textMap(Object? node, String path) {
  final Map<String, Object?> map = _map(node, path);
  return <String, String>{
    for (final MapEntry<String, Object?> entry in map.entries)
      entry.key: _text(entry.value, '$path.${entry.key}'),
  };
}
