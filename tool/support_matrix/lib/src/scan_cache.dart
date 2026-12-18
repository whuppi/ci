/// The cache of the scanner's lines, kept by the content of what it reads.
///
/// A scan reads the scanner, the package configuration and every `.dart` file
/// under the seam folders, so a hash of those names the scan: the same hash is
/// the same lines, and the scan is skipped.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// The folder under the current directory that holds the cached scan.
const String _cacheFolder = '.dart_tool/support_matrix';

/// The start of a cached scan's file name.
const String _filePrefix = 'scan-';

/// The end of a cached scan's file name.
const String _fileSuffix = '.txt';

/// The end of a compiled scanner's file name.
const String _snapshotSuffix = '.dill';

/// A sink that keeps the one digest it is given.
class _DigestKeeper implements Sink<Digest> {
  /// The digest, once the hash is closed.
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

/// [path] relative to the current directory, with `/` as the separator.
String _relative(String path) {
  String result = path.replaceAll('\\', '/');
  final String root = '${Directory.current.path.replaceAll('\\', '/')}/';
  if (result.startsWith(root)) {
    result = result.substring(root.length);
  }
  return result;
}

/// The SHA-256 hex of what a scan of [folders] reads: the file at
/// [scannerPath], the file at [packageConfigPath] (empty when missing), then
/// each `.dart` file under [folders], sorted by its path relative to the
/// current directory, as its path, a zero byte and its bytes.
///
/// Every part is followed by a zero byte. The order of [folders] does not
/// change the key.
String scanKey(
  List<String> folders,
  String packageConfigPath,
  String scannerPath,
) {
  final Set<String> paths = <String>{};
  for (final String folder in folders) {
    final Directory dir = Directory(folder);
    if (!dir.existsSync()) {
      throw FileSystemException('no such folder', folder);
    }
    for (final FileSystemEntity entity in dir.listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        paths.add(_relative(entity.path));
      }
    }
  }
  final List<String> sorted = paths.toList()..sort();
  final _DigestKeeper keeper = _DigestKeeper();
  final ByteConversionSink hash = sha256.startChunkedConversion(keeper);
  hash.add(File(scannerPath).readAsBytesSync());
  hash.add(const <int>[0]);
  final File config = File(packageConfigPath);
  if (config.existsSync()) {
    hash.add(config.readAsBytesSync());
  }
  hash.add(const <int>[0]);
  for (final String path in sorted) {
    hash.add(utf8.encode(path));
    hash.add(const <int>[0]);
    hash.add(File(path).readAsBytesSync());
    hash.add(const <int>[0]);
  }
  hash.close();
  return keeper.value.toString();
}

/// The SHA-256 hex of what a compiled scanner is made from: the bytes of the
/// file at [scannerPath], a zero byte, the bytes of [lockPath] (empty when
/// missing), a zero byte and the text [dartVersion].
String snapshotKey(String scannerPath, String lockPath, String dartVersion) {
  final _DigestKeeper keeper = _DigestKeeper();
  final ByteConversionSink hash = sha256.startChunkedConversion(keeper);
  hash.add(File(scannerPath).readAsBytesSync());
  hash.add(const <int>[0]);
  final File lock = File(lockPath);
  if (lock.existsSync()) {
    hash.add(lock.readAsBytesSync());
  }
  hash.add(const <int>[0]);
  hash.add(utf8.encode(dartVersion));
  hash.close();
  return keeper.value.toString();
}

/// The folder of the tool package that holds the scanner at [scannerPath].
///
/// A snapshot belongs to the tool, not to the folder the tool is run from, so
/// every run shares it.
String toolFolder(String scannerPath) =>
    File(scannerPath).parent.parent.path;

/// The kernel snapshot named by [key] under the tool package [toolFolder].
String snapshotPath(String toolFolder, String key) =>
    '$toolFolder/$_cacheFolder/$_filePrefix$key$_snapshotSuffix';

/// Compiles the Dart program at [scannerPath] to the snapshot named by [key]
/// in the scanner's own tool folder, and deletes every other snapshot there.
///
/// The compiler writes a temporary file that is renamed to the snapshot's name,
/// so two processes that compile at once both end with a whole file. Returns
/// null on success, or the compiler's output when it failed.
String? compileSnapshot(String scannerPath, String key) {
  final String target = snapshotPath(toolFolder(scannerPath), key);
  final Directory folder = File(target).parent..createSync(recursive: true);
  final String temporary = '$target.$pid.tmp';
  final ProcessResult result = Process.runSync(
    Platform.resolvedExecutable,
    <String>['compile', 'kernel', scannerPath, '-o', temporary],
  );
  if (result.exitCode != 0 || !File(temporary).existsSync()) {
    final File leftover = File(temporary);
    if (leftover.existsSync()) {
      leftover.deleteSync();
    }
    return '${result.stdout}${result.stderr}';
  }
  File(temporary).renameSync(target);
  final String keep = '$_filePrefix$key$_snapshotSuffix';
  for (final FileSystemEntity entity in folder.listSync()) {
    final String name = entity.uri.pathSegments.last;
    if (entity is File &&
        name.startsWith(_filePrefix) &&
        name.endsWith(_snapshotSuffix) &&
        name != keep) {
      try {
        entity.deleteSync();
      } on FileSystemException {
        // Another process removed it first.
      }
    }
  }
  return null;
}

/// The file that holds the scan named by [key].
File _scanFile(String key) =>
    File('$_cacheFolder/$_filePrefix$key$_fileSuffix');

/// The cached lines of the scan named by [key], or null when there are none
/// or the file cannot be read.
List<String>? readScan(String key) {
  try {
    final File file = _scanFile(key);
    if (!file.existsSync()) {
      return null;
    }
    return <String>[
      for (final String line in file.readAsStringSync().split('\n'))
        if (line.isNotEmpty) line,
    ];
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

/// Keeps [lines], one per line, as the scan named by [key], and deletes every
/// other cached scan, so the folder holds one.
void writeScan(String key, List<String> lines) {
  final Directory dir = Directory(_cacheFolder);
  dir.createSync(recursive: true);
  final String keep = '$_filePrefix$key$_fileSuffix';
  for (final FileSystemEntity entity in dir.listSync()) {
    final String name = _relative(entity.path).split('/').last;
    if (entity is File &&
        name.startsWith(_filePrefix) &&
        name.endsWith(_fileSuffix) &&
        name != keep) {
      entity.deleteSync();
    }
  }
  _scanFile(key).writeAsStringSync(
      <String>[for (final String line in lines) '$line\n'].join());
}
