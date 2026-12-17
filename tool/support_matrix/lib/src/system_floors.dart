import 'dart:io';

import 'package:yaml/yaml.dart';

/// A system whose floor is computed from a vendor's file, not typed in a table:
/// the reader of that file's format, the pin that holds its version, the folder
/// of its files under the system directory, and the parts the reader takes.
class ComputedSystem {
  /// Creates a binding.
  const ComputedSystem(this.id, this.reader, this.pin, this.folder, this.parts);

  /// The system id a table's `since` and a range's `tracks` name.
  final String id;

  /// The format reader: `bionic-map` or `glibc-abilist`.
  final String reader;

  /// The pin in the package's `tool/versions.env` that names the vendor's version.
  final String pin;

  /// The folder of the files under the system directory.
  final String folder;

  /// The bionic libraries of `bionic-map`, or the architectures of `glibc-abilist`.
  final List<String> parts;
}

/// The readers this tool has, by the format each one reads.
const List<String> readers = <String>['bionic-map', 'glibc-abilist'];

/// Reads the bindings of the computed systems from [yamlText], the tool's
/// `data/computed_systems.yaml`. Throws a FormatException for a binding that is
/// not complete or names no reader.
List<ComputedSystem> readComputedSystems(String yamlText) {
  final Object? root = loadYaml(yamlText);
  if (root is! YamlMap) {
    throw const FormatException('computed_systems: must be a map of systems');
  }
  final List<ComputedSystem> out = <ComputedSystem>[];
  for (final MapEntry<dynamic, dynamic> entry in root.entries) {
    final String id = '${entry.key}';
    final Object? value = entry.value;
    if (value is! YamlMap) {
      throw FormatException('computed_systems.$id: must be a map');
    }
    String text(String key) {
      final Object? v = value[key];
      if (v is! String || v.isEmpty) {
        throw FormatException('computed_systems.$id.$key: must be non-empty text');
      }
      return v;
    }

    final String reader = text('reader');
    if (!readers.contains(reader)) {
      throw FormatException('computed_systems.$id.reader: no reader named $reader');
    }
    final Object? parts = value['parts'];
    if (parts is! YamlList || parts.isEmpty || parts.any((Object? p) => p is! String)) {
      throw FormatException('computed_systems.$id.parts: must be a list of text');
    }
    out.add(ComputedSystem(
      id,
      reader,
      text('pin'),
      text('folder'),
      <String>[for (final Object? p in parts) '$p'],
    ));
  }
  return out;
}

/// The bindings the tool's data file gives, read from beside the tool.
List<ComputedSystem> computedSystemsOfTool(String toolDirectory) =>
    readComputedSystems(File('$toolDirectory/data/computed_systems.yaml').readAsStringSync());

final RegExp _mapHeader = RegExp(r'^([A-Za-z_]\w*)\s*\{(.*)$');
final RegExp _mapSymbol = RegExp(r'^\s+([A-Za-z_]\w*)\s*;\s*(?:#\s*(.*))?$');
final RegExp _introduced = RegExp(r'(?:^|\s)introduced=(\S+)');
final RegExp _archIntroduced = RegExp(r'introduced-\w+=');
final RegExp _ndkLibrary = RegExp(r'ndk_library\s*\{');
final RegExp _firstVersion = RegExp(r'first_version:\s*"([0-9]+)"');

/// The `introduced=N` of a comment, or null. An architecture-only tag is not one.
String? _genericIntroduced(String comment) => _introduced.firstMatch(comment)?.group(1);

final RegExp _apiLevelNumber = RegExp(r'^\d+$');

/// [value] of an `introduced=` tag when it is an API level number. A codename is
/// refused: Soong's map_files.md says a codename is one the build system knows
/// (api_levels.json), and that file is not pinned, so it is not mapped here.
String _apiLevel(String value, String where) {
  if (!_apiLevelNumber.hasMatch(value)) {
    throw FormatException('$where: introduced=$value is not an API level number; '
        'a codename is refused, its number is not in a pinned file');
  }
  return value;
}

/// The balanced `{...}` block of [text] that opens at [open].
String _block(String text, int open) {
  int depth = 0;
  for (int i = open; i < text.length; i++) {
    if (text[i] == '{') {
      depth++;
    } else if (text[i] == '}') {
      depth--;
      if (depth == 0) {
        return text.substring(open, i + 1);
      }
    }
  }
  throw FormatException('unclosed block at offset $open');
}

/// The `first_version` of the ndk_library of [mapFile] in a blueprint file.
String? ndkFirstVersion(String blueprint, String mapFile) {
  for (final Match module in _ndkLibrary.allMatches(blueprint)) {
    final String body = _block(blueprint, module.end - 1);
    if (body.contains('symbol_file: "$mapFile"')) {
      return _firstVersion.firstMatch(body)?.group(1);
    }
  }
  return null;
}

/// The floor of [symbol] in one symbol map file [text]: its symbol tag, else its
/// block's tag, else the library's [firstVersion]. Null when the file lacks it.
String? _mapFloor(String symbol, String text, String? firstVersion, String lib) {
  final List<String> found = <String>[];
  String? blockTag;
  bool blockArch = false;
  for (final String line in text.split('\n')) {
    final Match? header = _mapHeader.firstMatch(line);
    if (header != null) {
      final String comment = header.group(2)!;
      blockTag = _genericIntroduced(comment);
      blockArch = blockTag == null && _archIntroduced.hasMatch(comment);
      continue;
    }
    if (line.startsWith('}')) {
      blockTag = null;
      blockArch = false;
      continue;
    }
    final Match? entry = _mapSymbol.firstMatch(line);
    if (entry == null || entry.group(1) != symbol) {
      continue;
    }
    final String where = 'symbols.$symbol in $lib';
    final String comment = entry.group(2) ?? '';
    final String? own = _genericIntroduced(comment);
    if (own != null) {
      found.add(_apiLevel(own, where));
    } else if (_archIntroduced.hasMatch(comment) || blockArch) {
      throw FormatException('$where: an architecture-only introduced tag is not read');
    } else if (blockTag != null) {
      found.add(_apiLevel(blockTag, where));
    } else if (firstVersion != null) {
      found.add(firstVersion);
    } else {
      throw FormatException('$where: no introduced tag and no first_version in its blueprint');
    }
  }
  if (found.length > 1) {
    throw FormatException('symbols.$symbol: $lib lists it ${found.length} times');
  }
  return found.isEmpty ? null : found.single;
}

/// The floor of [symbol] read by the symbol-map reader: [maps] and [blueprints]
/// hold the text of each library's map file and blueprint, by library name, and
/// [libraries] lists the libraries in order. Null when no library lists the
/// symbol; throws when two do.
String? mapFloor(
  String symbol,
  Map<String, String> maps,
  Map<String, String> blueprints,
  List<String> libraries,
) {
  String? floor;
  String? from;
  for (final String lib in libraries) {
    final String? map = maps[lib];
    if (map == null) {
      continue;
    }
    final String? here = _mapFloor(
      symbol,
      map,
      ndkFirstVersion(blueprints[lib] ?? '', '$lib.map.txt'),
      lib,
    );
    if (here == null) {
      continue;
    }
    if (floor != null) {
      throw FormatException('symbols.$symbol: both $from and $lib list it');
    }
    floor = here;
    from = lib;
  }
  return floor;
}

int _compareVersions(String a, String b) {
  final List<int> x = a.split('.').map(int.parse).toList();
  final List<int> y = b.split('.').map(int.parse).toList();
  for (int i = 0; i < x.length || i < y.length; i++) {
    final int p = i < x.length ? x[i] : 0;
    final int q = i < y.length ? y[i] : 0;
    if (p != q) {
      return p.compareTo(q);
    }
  }
  return 0;
}

/// The earliest `GLIBC_x.y` version of [symbol] in one abilist file, or null.
String? _earliestGlibc(String symbol, String abilist) {
  String? best;
  for (final String line in abilist.split('\n')) {
    final List<String> parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 2 || parts[1] != symbol || !parts[0].startsWith('GLIBC_')) {
      continue;
    }
    final String version = parts[0].substring('GLIBC_'.length);
    if (best == null || _compareVersions(version, best) < 0) {
      best = version;
    }
  }
  return best;
}

/// The floor of [symbol] read by the abilist reader: the later of its earliest
/// version in each architecture's abilist, keyed by architecture. Null when an
/// architecture lacks it.
String? abilistFloor(String symbol, Map<String, String> abilists) {
  String? floor;
  for (final String arch in abilists.keys) {
    final String? version = _earliestGlibc(symbol, abilists[arch]!);
    if (version == null) {
      return null;
    }
    if (floor == null || _compareVersions(version, floor) > 0) {
      floor = version;
    }
  }
  return floor;
}

String _read(String path) {
  final File file = File(path);
  if (!file.existsSync()) {
    throw FormatException('no such file: $path');
  }
  return file.readAsStringSync();
}

/// The computed floors of the native [rows] that [called] names, for each of
/// [systems] the model [tracked]. [system] is the folder of the vendor files, laid
/// out as each binding's `folder`: a `bionic-map` binding reads
/// `<folder>/<lib>.map.txt` and `<folder>/<lib>.bp` for each of its parts,
/// and a `glibc-abilist` binding reads `<folder>/<arch>.abilist` for each part.
/// A tracked binding with no [system] is a FormatException: the files are needed.
Map<String, Map<String, String>> withComputedFloors(
  Map<String, Map<String, String>> rows,
  Iterable<String> called,
  Set<String> tracked,
  Directory? system,
  List<ComputedSystem> systems,
) {
  final Map<String, Map<String, String>> out = <String, Map<String, String>>{
    for (final MapEntry<String, Map<String, String>> row in rows.entries)
      row.key: Map<String, String>.of(row.value),
  };
  final Set<String> names = called.where(rows.containsKey).toSet();
  for (final ComputedSystem binding in systems) {
    if (!tracked.contains(binding.id) || names.isEmpty) {
      continue;
    }
    if (system == null) {
      throw FormatException('a computed system (${binding.id}) needs the vendor files: '
          'pass --system DIR, which lock.sh fills from the pin ${binding.pin}');
    }
    final String folder = '${system.path}/${binding.folder}';
    if (binding.reader == 'bionic-map') {
      final Map<String, String> maps = <String, String>{};
      final Map<String, String> blueprints = <String, String>{};
      for (final String lib in binding.parts) {
        maps[lib] = _read('$folder/$lib.map.txt');
        blueprints[lib] = _read('$folder/$lib.bp');
      }
      for (final String name in names) {
        final String? floor = mapFloor(name, maps, blueprints, binding.parts);
        if (floor == null) {
          throw FormatException('symbols.$name: no symbol map of ${binding.id} lists it');
        }
        out[name]![binding.id] = floor;
      }
    } else {
      final Map<String, String> abilists = <String, String>{
        for (final String arch in binding.parts) arch: _read('$folder/$arch.abilist'),
      };
      for (final String name in names) {
        final String? floor = abilistFloor(name, abilists);
        if (floor == null) {
          throw FormatException('symbols.$name: no ${binding.id} abilist of the parts has it');
        }
        out[name]![binding.id] = floor;
      }
    }
  }
  return out;
}
