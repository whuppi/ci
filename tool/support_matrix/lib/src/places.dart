/// The places a row can run: the runner labels the tool knows and the machines
/// that can stand in for one of them, read from a data file beside the tool.
/// The tables are data, not code: this file names no label and no machine.
library;

import 'dart:convert';
import 'dart:io';

import 'types.dart';

/// The path of the places file: `data/places.json` beside the tool package,
/// found from this file's own place.
final String placesPath =
    '${File.fromUri(Platform.script).parent.parent.path}/data/places.json';

/// What a runner label stands for.
class Label {
  /// Creates a label.
  const Label(this.title, this.os, this.cpu,
      {this.version, this.tools = const <String, String>{}});

  /// The standard short name in row names.
  final String title;

  /// The operating system.
  final String os;

  /// The processor, `x64` or `arm64`.
  final String cpu;

  /// The system's major version; stated for the claimed system.
  final String? version;

  /// The major version of each tool of the file's `tools`, by its name.
  final Map<String, String> tools;
}

/// A machine that can stand in for a label.
class Machine {
  /// Creates a machine.
  const Machine({
    required this.name,
    required this.standsFor,
    required this.host,
    required this.keys,
    required this.os,
    required this.version,
    required this.tools,
    required this.cpu,
    required this.bootMinutes,
    required this.loginMinutes,
    required this.slowdown,
    required this.secret,
    required this.lacks,
    required this.notShown,
  });

  /// The machine's name, as `virtual_mac` holds it.
  final String name;

  /// The labels the machine serves (`for`).
  final List<String> standsFor;

  /// The label the machine boots on.
  final String host;

  /// The row keys that boot it.
  final Map<String, String> keys;

  /// The system, its version and its processor.
  final String os, version, cpu;

  /// The version of each tool of the file's `tools`, empty when the machine
  /// has it not.
  final Map<String, String> tools;

  /// The minutes its boot takes, and the minutes more that a login at its
  /// screen takes.
  final int bootMinutes, loginMinutes;

  /// How many times slower than the hosted runner it may be.
  final int slowdown;

  /// Whether it needs the image key.
  final bool secret;

  /// Row key to why the machine cannot run a row that carries it.
  final Map<String, String> lacks;

  /// What a run in it does not show.
  final String notShown;

  /// The first row key of [keys] that the machine lacks, or null: a key counts
  /// when the row carries it with a value that is neither empty nor `false`.
  String? lackedBy(Map<String, String> rowKeys) {
    for (final String key in lacks.keys) {
      if (_set(rowKeys[key])) {
        return key;
      }
    }
    return null;
  }
}

/// The labels and machines of the places file.
class Places {
  /// Creates a table.
  const Places([
    this.labels = const <String, Label>{},
    this.machines = const <String, Machine>{},
    this.claimedOs = '',
    this.login = const <String, String>{},
  ]);

  /// The system whose rows claim their label: their row names it, and a run
  /// compares it with the machine it finds.
  final String claimedOs;

  /// The row keys of a row that needs a login at a screen: a key counts when
  /// its value is the one here, or, where the file gives none, is neither
  /// empty nor `false`.
  final Map<String, String> login;

  /// Whether a row of [keys] needs a login.
  bool needsLogin(Map<String, String> keys) => login.entries.any(
      (MapEntry<String, String> e) => e.value.isEmpty
          ? _set(keys[e.key])
          : keys[e.key] == e.value);

  /// Label name to what it stands for.
  final Map<String, Label> labels;

  /// Machine name to the machine.
  final Map<String, Machine> machines;

  /// Label name to its standard title.
  Map<String, String> get titles => <String, String>{
        for (final MapEntry<String, Label> e in labels.entries)
          e.key: e.value.title,
      };

  /// The machine that serves [label], or null.
  Machine? machineFor(String label) {
    for (final Machine machine in machines.values) {
      if (machine.standsFor.contains(label)) {
        return machine;
      }
    }
    return null;
  }
}

bool _set(String? value) => value != null && value.isNotEmpty && value != 'false';

/// The places read from the file at [path], default [placesPath]. A file that
/// is not there, or does not have the shape, is a [FormatException] naming the
/// place.
Places readPlaces([String? path]) {
  final String file = path ?? placesPath;
  final File source = File(file);
  if (!source.existsSync()) {
    throw FormatException('places: $file does not exist');
  }
  return parsePlaces(source.readAsStringSync());
}

/// The places of the JSON text [text].
Places parsePlaces(String text) {
  final Object? root;
  try {
    root = jsonDecode(text);
  } on FormatException catch (error) {
    throw FormatException('places: ${error.message}');
  }
  final Map<String, Object?> top = _object(
      root, 'places', const <String>{'claimed_os', 'tools', 'login', 'labels', 'machines'});
  final String claimed = _text(top, 'claimed_os', 'places');
  final Object? toolList = top['tools'];
  if (toolList is! List<Object?> || toolList.any((Object? t) => t is! String)) {
    throw const FormatException('places.tools: must be a list of names');
  }
  final List<String> tools = toolList.cast<String>();
  final Map<String, Object?> loginIn = _object(top['login'], 'places.login');
  final Map<String, String> login = <String, String>{};
  for (final MapEntry<String, Object?> entry in loginIn.entries) {
    final Object? value = entry.value;
    if (value is! String) {
      throw FormatException('places.login.${entry.key}: must be text, empty for any value');
    }
    login[entry.key] = value;
  }
  final Map<String, Label> labels = <String, Label>{};
  for (final MapEntry<String, Object?> entry in _object(top['labels'], 'places.labels').entries) {
    final String at = 'places.labels.${entry.key}';
    final Map<String, Object?> map =
        _object(entry.value, at, <String>{'title', 'os', 'cpu', 'version', ...tools});
    final String os = _text(map, 'os', at);
    final bool claims = os == claimed;
    labels[entry.key] = Label(
      _text(map, 'title', at),
      os,
      _text(map, 'cpu', at),
      version: claims ? _text(map, 'version', at) : null,
      tools: <String, String>{
        if (claims)
          for (final String tool in tools) tool: _text(map, tool, at),
      },
    );
  }
  final Map<String, Machine> machines = <String, Machine>{};
  for (final MapEntry<String, Object?> entry in _object(top['machines'], 'places.machines').entries) {
    final String at = 'places.machines.${entry.key}';
    final Map<String, Object?> map = _object(entry.value, at, <String>{
      'for', 'host', 'keys', 'os', 'version', 'cpu', 'boot_minutes',
      'login_minutes', 'slowdown', 'secret', 'lacks', 'not_shown', ...tools,
    });
    final Object? standsFor = map['for'];
    if (standsFor is! List<Object?> || standsFor.isEmpty || standsFor.any((Object? l) => l is! String)) {
      throw FormatException('$at.for: must be a list of labels');
    }
    final Object? secret = map['secret'];
    if (secret is! bool) {
      throw FormatException('$at.secret: must be true or false');
    }
    final Map<String, String> has = <String, String>{};
    for (final String tool in tools) {
      final Object? version = map[tool];
      if (version is! String) {
        throw FormatException('$at.$tool: must be text, empty for a machine that has it not');
      }
      has[tool] = version;
    }
    machines[entry.key] = Machine(
      name: entry.key,
      standsFor: standsFor.cast<String>(),
      host: _text(map, 'host', at),
      keys: _texts(map['keys'], '$at.keys'),
      os: _text(map, 'os', at),
      version: _text(map, 'version', at),
      tools: has,
      cpu: _text(map, 'cpu', at),
      bootMinutes: _count(map, 'boot_minutes', at, 0),
      loginMinutes: _count(map, 'login_minutes', at, 0),
      slowdown: _count(map, 'slowdown', at, 1),
      secret: secret,
      lacks: _texts(map['lacks'], '$at.lacks'),
      notShown: _text(map, 'not_shown', at),
    );
  }
  return Places(labels, machines, claimed, login);
}

/// What is wrong in [places]: a machine of another system than a label it
/// stands for, a host that cannot boot it or a key that no row action knows,
/// and a label with two machines. [rowKeys] is the row keys the actions know.
List<Problem> checkPlaces(Places places, Set<String> rowKeys) {
  final List<Problem> problems = <Problem>[];
  final Map<String, String> servedBy = <String, String>{};
  for (final Machine machine in places.machines.values) {
    final String at = 'places.machines.${machine.name}';
    for (final String name in machine.standsFor) {
      final String? other = servedBy[name];
      if (other != null) {
        problems.add(Problem('virtual-mac-twice',
            '$at.for: "$name" has the machine $other already; a label has one'));
      }
      servedBy[name] = machine.name;
      final Label? label = places.labels[name];
      if (label == null) {
        problems.add(Problem('virtual-mac-system', '$at.for: "$name" is not a label of the table'));
        continue;
      }
      // A machine without a tool claims none of it: the system and the
      // processor carry the row's claim, and a check that needs the tool
      // states no_virtual_mac.
      final bool sameTools = label.tools.entries.every((MapEntry<String, String> t) {
        final String has = machine.tools[t.key] ?? '';
        return has.isEmpty || _major(has) == t.value;
      });
      if (machine.os != label.os ||
          _major(machine.version) != label.version ||
          !sameTools ||
          machine.cpu != label.cpu) {
        problems.add(Problem('virtual-mac-system',
            '$at.for: "$name" is ${_system(label.os, label.version ?? '', label.tools, label.cpu)}, '
            'and ${machine.name} is ${_system(machine.os, machine.version, machine.tools, machine.cpu)}'));
      }
    }
    if (machine.standsFor.contains(machine.host)) {
      problems.add(Problem('virtual-mac-host',
          '$at.host: "${machine.host}" is a label the machine serves; a run tells the two apart by the label the plan answers'));
    } else if (!places.labels.containsKey(machine.host)) {
      problems.add(Problem('virtual-mac-host', '$at.host: "${machine.host}" is not a label of the table'));
    } else if (places.machineFor(machine.host) != null) {
      problems.add(Problem('virtual-mac-host',
          '$at.host: "${machine.host}" has a machine itself, so nothing boots on it'));
    }
    for (final String key in machine.keys.keys) {
      if (!rowKeys.contains(key)) {
        problems.add(Problem('virtual-mac-host', '$at.keys.$key: "$key" is not a key the row actions know'));
      }
    }
  }
  return problems;
}

String _major(String version) => version.split('.').first;

String _system(String os, String version, Map<String, String> tools, String cpu) {
  final String extra = <String>[
    for (final MapEntry<String, String> t in tools.entries)
      t.value.isEmpty ? 'no ${t.key}' : '${t.key} ${t.value}',
  ].join(' and ');
  return '$os $version${extra.isEmpty ? '' : ' with $extra'} on $cpu';
}

Map<String, Object?> _object(Object? node, String at, [Set<String>? keys]) {
  if (node is! Map<String, Object?>) {
    throw FormatException('$at: must be an object');
  }
  if (keys != null) {
    for (final String key in node.keys) {
      if (!keys.contains(key)) {
        throw FormatException('$at.$key: is not a known key');
      }
    }
  }
  return node;
}

String _text(Map<String, Object?> map, String key, String at) {
  final Object? value = map[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('$at.$key: must be text');
  }
  return value;
}

Map<String, String> _texts(Object? node, String at) {
  final Map<String, Object?> map = _object(node, at);
  return <String, String>{
    for (final String key in map.keys) key: _text(map, key, at),
  };
}

int _count(Map<String, Object?> map, String key, String at, int least) {
  final Object? value = map[key];
  if (value is! int || value < least) {
    throw FormatException('$at.$key: must be a whole number, $least or above');
  }
  return value;
}
