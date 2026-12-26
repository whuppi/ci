/// Builds every file under `test/doc_samples/web/` for the web, in one build.
///
/// dart2js checks the JS interop of every library it reads, also in a function
/// that nothing calls, so an entry that only imports the files proves them.
library;

import 'dart:io';

import 'rules.dart';

const String _webFolder = '$samplesFolder/web';
const String _outFolder = '.dart_tool/doc_samples';

/// Compiles the files [paths] and returns whether they compile. The compiler's
/// messages go to this program's own output.
Future<bool> buildForWeb(List<String> paths) async {
  if (paths.isEmpty) {
    throw const ToolError(
      '$_webFolder/ has no Dart file, so there is nothing to build.',
    );
  }
  final config = _packageConfig();
  final entry = File('$_outFolder/web_entry.dart');
  entry.parent.createSync(recursive: true);
  entry.writeAsStringSync(
    [
      for (final (index, path) in paths.indexed)
        "import '../../$path' as sample$index;",
      '',
      'void main() {}',
      '',
    ].join('\n'),
  );

  final dart = (Platform.environment['DART'] ?? 'dart').trim().split(
    RegExp(r'\s+'),
  );
  final Process process;
  try {
    process = await Process.start(dart.first, [
      ...dart.skip(1),
      'compile',
      'js',
      '--packages=$config',
      '-o',
      '$_outFolder/web_entry.dart.js',
      entry.path,
    ], mode: ProcessStartMode.inheritStdio);
  } on ProcessException catch (error) {
    throw ToolError('cannot run ${dart.first}: ${error.message}');
  }
  return await process.exitCode == 0;
}

/// The package config that resolves the samples' imports: the sample folder's
/// own when it is a package, or else the root package's.
String _packageConfig() {
  const config = '.dart_tool/package_config.json';
  final pubspec = File('$samplesFolder/pubspec.yaml');
  final nested =
      pubspec.existsSync() &&
      !RegExp(
        r'^resolution:\s*workspace\b',
        multiLine: true,
      ).hasMatch(pubspec.readAsStringSync());
  final path = nested ? '$samplesFolder/$config' : config;
  if (!File(path).existsSync()) {
    throw ToolError(
      '$path is missing. Run `dart pub get` in '
      '${nested ? '$samplesFolder/' : 'the package root'} first.',
    );
  }
  return path;
}
