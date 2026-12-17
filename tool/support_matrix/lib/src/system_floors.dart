import 'dart:io';

/// The systems whose floor is computed from the vendor's own files, never typed
/// in a table: android from bionic's map files, linux from glibc's abilist files.
const List<String> computedSystems = <String>['android', 'linux'];

/// The bionic libraries whose map files a native symbol may sit in.
const List<String> bionicLibraries = <String>['libc', 'libm', 'libdl'];

/// The architectures whose glibc abilist file is read; the floor is the later of them.
const List<String> glibcArches = <String>['x86_64', 'aarch64'];

final RegExp _mapHeader = RegExp(r'^([A-Za-z_]\w*)\s*\{(.*)$');
final RegExp _mapSymbol = RegExp(r'^\s+([A-Za-z_]\w*)\s*;\s*(?:#\s*(.*))?$');
final RegExp _introduced = RegExp(r'(?:^|\s)introduced=(\S+)');
final RegExp _archIntroduced = RegExp(r'introduced-\w+=');
final RegExp _ndkLibrary = RegExp(r'ndk_library\s*\{');
final RegExp _firstVersion = RegExp(r'first_version:\s*"([0-9]+)"');

/// The `introduced=N` of a comment, or null. An architecture-only tag is not one.
String? _genericIntroduced(String comment) => _introduced.firstMatch(comment)?.group(1);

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

/// The `first_version` of the ndk_library of [mapFile] in an Android.bp file.
String? ndkFirstVersion(String blueprint, String mapFile) {
  for (final Match module in _ndkLibrary.allMatches(blueprint)) {
    final String body = _block(blueprint, module.end - 1);
    if (body.contains('symbol_file: "$mapFile"')) {
      return _firstVersion.firstMatch(body)?.group(1);
    }
  }
  return null;
}

/// The floor of [symbol] in one bionic map file [text]: its symbol tag, else its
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
      found.add(own);
    } else if (_archIntroduced.hasMatch(comment) || blockArch) {
      throw FormatException('$where: an architecture-only introduced tag is not read');
    } else if (blockTag != null) {
      found.add(blockTag);
    } else if (firstVersion != null) {
      found.add(firstVersion);
    } else {
      throw FormatException('$where: no introduced tag and no first_version in Android.bp');
    }
  }
  if (found.length > 1) {
    throw FormatException('symbols.$symbol: $lib lists it ${found.length} times');
  }
  return found.isEmpty ? null : found.single;
}

/// The android floor of [symbol]: [maps] and [blueprints] hold the text of each
/// bionic library's map file and Android.bp, by library name. Null when no
/// library lists the symbol; throws when two do.
String? bionicFloor(
  String symbol,
  Map<String, String> maps,
  Map<String, String> blueprints,
) {
  String? floor;
  String? from;
  for (final String lib in bionicLibraries) {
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

/// The linux floor of [symbol]: the later of its earliest version in each
/// architecture's abilist, keyed by architecture. Null when one lacks it.
String? glibcFloor(String symbol, Map<String, String> abilists) {
  String? floor;
  for (final String arch in glibcArches) {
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

/// The computed floors of the native [rows] that [called] names, for the systems
/// the model [tracked]. The files are read from [system]: `bionic/<lib>.map.txt`,
/// `bionic/<lib>.Android.bp` for each bionic library, and
/// `glibc/<arch>.abilist` for each architecture. Null [system] with a tracked
/// computed system is a FormatException: the files are needed.
Map<String, Map<String, String>> withComputedFloors(
  Map<String, Map<String, String>> rows,
  Iterable<String> called,
  Set<String> tracked,
  Directory? system,
) {
  final Map<String, Map<String, String>> out = <String, Map<String, String>>{
    for (final MapEntry<String, Map<String, String>> row in rows.entries)
      row.key: Map<String, String>.of(row.value),
  };
  final bool android = tracked.contains('android');
  final bool linux = tracked.contains('linux');
  if (!android && !linux) {
    return out;
  }
  final Set<String> names = called.where(rows.containsKey).toSet();
  if (names.isEmpty) {
    return out;
  }
  if (system == null) {
    throw FormatException(
        'a computed system (${<String>[if (android) 'android', if (linux) 'linux'].join(', ')}) '
        'needs the vendor files: pass --system DIR, which lock.sh fills from the pins');
  }
  final Map<String, String> maps = <String, String>{};
  final Map<String, String> blueprints = <String, String>{};
  if (android) {
    for (final String lib in bionicLibraries) {
      maps[lib] = _read('${system.path}/bionic/$lib.map.txt');
      blueprints[lib] = _read('${system.path}/bionic/$lib.Android.bp');
    }
  }
  final Map<String, String> abilists = <String, String>{};
  if (linux) {
    for (final String arch in glibcArches) {
      abilists[arch] = _read('${system.path}/glibc/$arch.abilist');
    }
  }
  for (final String name in names) {
    if (android) {
      final String? floor = bionicFloor(name, maps, blueprints);
      if (floor == null) {
        throw FormatException('symbols.$name: no bionic map file lists it');
      }
      out[name]!['android'] = floor;
    }
    if (linux) {
      final String? floor = glibcFloor(name, abilists);
      if (floor == null) {
        throw FormatException('symbols.$name: glibc has no version of it in an abilist');
      }
      out[name]!['linux'] = floor;
    }
  }
  return out;
}
