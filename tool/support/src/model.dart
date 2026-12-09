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
  _only(top, '', const <String>{'machines', 'worlds', 'roadmap'});

  final Map<String, Map<String, String>> machines =
      <String, Map<String, String>>{};
  final Map<String, Object?> machinesIn = _map(_need(top, '', 'machines'), 'machines');
  for (final MapEntry<String, Object?> entry in machinesIn.entries) {
    final String path = 'machines.${entry.key}';
    final Map<String, Object?> values = _map(entry.value, path);
    machines[entry.key] = <String, String>{
      for (final MapEntry<String, Object?> value in values.entries)
        value.key: _text(value.value, '$path.${value.key}'),
    };
  }

  final Map<String, Object?> worldsIn = _map(_need(top, '', 'worlds'), 'worlds');
  final List<World> worlds = <World>[
    for (final MapEntry<String, Object?> entry in worldsIn.entries)
      _world(entry.key, entry.value),
  ];

  String? roadmap;
  if (top.containsKey('roadmap')) {
    roadmap = _string(top['roadmap'], 'roadmap');
  }
  return Model(machines, worlds, roadmap);
}

Object? _load(String yamlText) {
  try {
    return loadYaml(yamlText);
  } on YamlException catch (error) {
    throw FormatException('yaml: ${error.message}');
  }
}

World _world(String name, Object? node) {
  final String path = 'worlds.$name';
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{
    'runs',
    'factors',
    'never',
    'independent',
    'groups',
    'verdicts',
  });

  final List<String> runs = <String>[
    for (final MapEntry<int, Object?> item
        in _list(_need(map, path, 'runs'), '$path.runs').asMap().entries)
      _text(item.value, '$path.runs[${item.key}]'),
  ];
  if (runs.isEmpty) {
    throw FormatException('$path.runs: needs at least one target');
  }

  final Map<String, Object?> factorsIn =
      _map(_need(map, path, 'factors'), '$path.factors');
  if (factorsIn.isEmpty) {
    throw FormatException('$path.factors: needs at least one factor');
  }
  final List<Factor> factors = <Factor>[
    for (final MapEntry<String, Object?> entry in factorsIn.entries)
      _factor(entry.key, entry.value, '$path.factors.${entry.key}'),
  ];
  final Set<String> names = <String>{for (final Factor f in factors) f.name};
  final Map<String, Set<String>> valuesOf = <String, Set<String>>{
    for (final Factor f in factors) f.name: f.values.toSet(),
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

  final List<Set<String>> groups = <Set<String>>[];
  if (map.containsKey('groups')) {
    final List<Object?> items = _list(map['groups'], '$path.groups');
    for (int i = 0; i < items.length; i++) {
      final String at = '$path.groups[$i]';
      final List<Object?> group = _list(items[i], at);
      if (group.isEmpty) {
        throw FormatException('$at: needs at least one factor');
      }
      groups.add(<String>{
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

  return World(name, runs, factors, never, independent, groups, rules);
}

Factor _factor(String name, Object? node, String path) {
  final Map<String, Object?> map = _map(node, path);
  _only(map, path, const <String>{'values', 'from'});
  final List<Object?> raw = _list(_need(map, path, 'values'), '$path.values');
  if (raw.isEmpty) {
    throw FormatException('$path.values: needs at least one value');
  }
  final List<String> values = <String>[
    for (int i = 0; i < raw.length; i++) _text(raw[i], '$path.values[$i]'),
  ];
  if (values.toSet().length != values.length) {
    throw FormatException('$path.values: has a duplicate value');
  }
  final String from = _string(_need(map, path, 'from'), '$path.from');
  final Binding binding;
  if (from == 'machine') {
    binding = const MachineBinding();
  } else if (from.startsWith('arg ') && from.substring(4).trim().isNotEmpty) {
    binding = ArgBinding(from.substring(4).trim());
  } else if (from.startsWith('row ') && from.substring(4).trim().isNotEmpty) {
    binding = RowBinding(from.substring(4).trim());
  } else {
    throw FormatException(
        '$path.from: must be "machine", "arg NAME" or "row KEY", got "$from"');
  }
  return Factor(name, values, binding);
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

/// A scalar read as its text, so `3.11` and `true` can be factor values.
String _text(Object? node, String path) {
  if (node is String || node is num || node is bool) {
    return node.toString();
  }
  throw FormatException('$path: must be a single value');
}
