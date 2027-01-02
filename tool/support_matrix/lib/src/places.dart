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
      {this.version, this.tools = const <String, String>{}, this.drawn = false});

  /// Whether its runners are many kinds, of which ci counted the shares, so a
  /// row may draw again for one it asks for.
  final bool drawn;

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
    this.musts = const <String, List<String>>{},
    this.pace,
  });

  /// What the processor of its host must have, by trait (`musts`); judged by
  /// `actions/hardware` before anything is fetched.
  final Map<String, List<String>> musts;

  /// The place of the table's `pace` that measured it (`pace`), or null.
  final String? pace;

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

/// A processor the table counted on a hosted runner.
class Processor {
  /// Creates a processor.
  const Processor({required this.name, required this.match, required this.maker, required this.level, required this.share});

  /// Its short name in the table and in what ci says.
  final String name;

  /// The text its own name holds, as the system reports it.
  final String match;

  /// `intel` or `amd`.
  final String maker;

  /// Its x86-64 level, or null when ci never saw one.
  final String? level;

  /// Its share of the draws counted, in percent.
  final int share;
}

/// How fast the counted processors were, by the place that does the work.
class Pace {
  /// Creates the tables.
  const Pace({this.slowFrom = 0, this.places = const <String, Map<String, Map<String, double>>>{}});

  /// The multiple of the fastest processor of a place at which one is slow.
  final double slowFrom;

  /// Place name to processor name to its parts, each a multiple of the fastest.
  final Map<String, Map<String, Map<String, double>>> places;
}

/// The labels and machines of the places file.
class Places {
  /// Creates a table.
  const Places([
    this.labels = const <String, Label>{},
    this.machines = const <String, Machine>{},
    this.claimedOs = '',
    this.login = const <String, String>{},
    this.processors = const <String, Processor>{},
    this.levels = const <String, List<String>>{},
    this.pace = const Pace(),
    this.paceByKey = const <String, String>{},
    this.mustDraws = 1,
    this.wishDraws = 1,
  ]);

  /// How many draws a row with a must, and one with only a wish, may take.
  final int mustDraws, wishDraws;

  /// Processor name to the processor.
  final Map<String, Processor> processors;

  /// x86-64 level to the flags it adds.
  final Map<String, List<String>> levels;

  /// The measured pace of the processors.
  final Pace pace;

  /// Row key to the place of [pace] that measured what a row with it runs in
  /// (`pace_by_key`): a simulator, say.
  final Map<String, String> paceByKey;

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
      root, 'places', const <String>{'claimed_os', 'tools', 'login', 'labels', 'machines', 'levels', 'processors', 'pace', 'pace_by_key', 'draws'});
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
        _object(entry.value, at, <String>{'title', 'os', 'cpu', 'version', 'drawn', ...tools});
    final Object drawn = map['drawn'] ?? false;
    if (drawn is! bool) {
      throw FormatException('$at.drawn: must be true or false');
    }
    final String os = _text(map, 'os', at);
    final bool claims = os == claimed;
    labels[entry.key] = Label(
      _text(map, 'title', at),
      os,
      _text(map, 'cpu', at),
      version: claims ? _text(map, 'version', at) : null,
      drawn: drawn,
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
      'login_minutes', 'slowdown', 'secret', 'lacks', 'not_shown', 'musts', 'pace', ...tools,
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
      musts: map.containsKey('musts') ? _lists(map['musts'], '$at.musts') : const <String, List<String>>{},
      pace: map.containsKey('pace') ? _text(map, 'pace', at) : null,
    );
  }
  final Map<String, List<String>> levels =
      top.containsKey('levels') ? _lists(top['levels'], 'places.levels') : const <String, List<String>>{};
  final Map<String, Processor> processors = _processors(top['processors'], levels);
  final Pace pace = _pace(top['pace'], processors);
  final Map<String, String> byKey = top.containsKey('pace_by_key')
      ? _texts(top['pace_by_key'], 'places.pace_by_key')
      : const <String, String>{};
  for (final (String, String?) named in <(String, String?)>[
    for (final MapEntry<String, String> e in byKey.entries) ('places.pace_by_key.${e.key}', e.value),
    for (final Machine m in machines.values) ('places.machines.${m.name}.pace', m.pace),
  ]) {
    if (named.$2 != null && !pace.places.containsKey(named.$2)) {
      throw FormatException('${named.$1}: "${named.$2}" is not a place of places.pace');
    }
  }
  final Set<String> words = <String>{for (final List<String> f in levels.values) ...f, ...levels.keys};
  for (final Machine machine in machines.values) {
    for (final MapEntry<String, List<String>> e in machine.musts.entries) {
      if (e.key != 'has' || e.value.any((String w) => !words.contains(w))) {
        throw FormatException('places.machines.${machine.name}.musts: only has, of the flags and levels of places.levels');
      }
    }
  }
  int must = 1, wish = 1;
  if (top.containsKey('draws')) {
    final Map<String, Object?> draws = _object(top['draws'], 'places.draws', const <String>{'must', 'wish'});
    must = _count(draws, 'must', 'places.draws', 2);
    wish = _count(draws, 'wish', 'places.draws', 2);
  }
  return Places(labels, machines, claimed, login, processors, levels, pace, byKey, must, wish);
}

Map<String, List<String>> _lists(Object? node, String at) => <String, List<String>>{
      for (final MapEntry<String, Object?> e in _object(node, at).entries)
        e.key: switch (e.value) {
          final List<Object?> l when l.isNotEmpty && l.every((Object? w) => w is String) => l.cast<String>(),
          _ => throw FormatException('$at.${e.key}: must be a list of words'),
        },
    };

Map<String, Processor> _processors(Object? node, Map<String, List<String>> levels) {
  if (node == null) {
    return const <String, Processor>{};
  }
  final Map<String, Processor> processors = <String, Processor>{};
  int shares = 0;
  for (final MapEntry<String, Object?> entry in _object(node, 'places.processors').entries) {
    final String at = 'places.processors.${entry.key}';
    final Map<String, Object?> map = _object(entry.value, at, const <String>{'match', 'maker', 'level', 'share'});
    final String maker = _text(map, 'maker', at);
    if (maker != 'intel' && maker != 'amd') {
      throw FormatException('$at.maker: intel or amd');
    }
    final String? level = map.containsKey('level') ? _text(map, 'level', at) : null;
    if (level != null && !levels.containsKey(level)) {
      throw FormatException('$at.level: "$level" is not a level of places.levels');
    }
    final int share = _count(map, 'share', at, 1);
    shares += share;
    processors[entry.key] =
        Processor(name: entry.key, match: _text(map, 'match', at), maker: maker, level: level, share: share);
  }
  if (shares > 100) {
    throw const FormatException('places.processors: the shares add up to more than 100');
  }
  return processors;
}

Pace _pace(Object? node, Map<String, Processor> processors) {
  if (node == null) {
    return const Pace();
  }
  final Map<String, Object?> map = _object(node, 'places.pace');
  final Object? slowFrom = map['slow_from'];
  if (slowFrom is! num || slowFrom <= 1) {
    throw const FormatException('places.pace.slow_from: a number above 1');
  }
  _text(map, 'unit', 'places.pace');
  final Map<String, Map<String, Map<String, double>>> places = <String, Map<String, Map<String, double>>>{};
  for (final MapEntry<String, Object?> place in map.entries) {
    if (place.key == 'slow_from' || place.key == 'unit') {
      continue;
    }
    final String at = 'places.pace.${place.key}';
    final Map<String, Map<String, double>> measured = <String, Map<String, double>>{};
    for (final MapEntry<String, Object?> one in _object(place.value, at).entries) {
      if (one.key == 'measured') {
        continue;
      }
      if (!processors.containsKey(one.key)) {
        throw FormatException('$at.${one.key}: is not a processor of places.processors');
      }
      final Map<String, Object?> line = _object(one.value, '$at.${one.key}', const <String>{'jobs', 'parts'});
      final Map<String, Object?> parts = _object(line['parts'], '$at.${one.key}.parts');
      measured[one.key] = <String, double>{
        for (final MapEntry<String, Object?> p in parts.entries)
          p.key: p.value is num
              ? (p.value! as num).toDouble()
              : throw FormatException('$at.${one.key}.parts.${p.key}: must be a number'),
      };
    }
    places[place.key] = measured;
  }
  return Pace(slowFrom: slowFrom.toDouble(), places: places);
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
