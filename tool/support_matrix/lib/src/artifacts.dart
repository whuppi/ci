/// The table of the files a package ships, read and matched to cells.
library;

import 'types.dart';

final RegExp _columnsLine = RegExp(r'^#\s*columns:(.+)$');

/// The lines of an artifact table as maps from column name to value. [path]
/// names the file in the messages. Throws a [FormatException] for a table with
/// no `# columns:` line, or a line whose fields are not the columns' number.
List<Map<String, String>> readArtifactTable(String text, String path) {
  final List<String> lines = text.split('\n');
  List<String>? columns;
  final List<Map<String, String>> rows = <Map<String, String>>[];
  for (int i = 0; i < lines.length; i++) {
    final String line = lines[i];
    if (line.trim().isEmpty) {
      continue;
    }
    if (line.startsWith('#')) {
      final RegExpMatch? named = _columnsLine.firstMatch(line);
      if (named != null && columns == null) {
        columns = named.group(1)!.trim().split(RegExp(r'\s+'));
      }
      continue;
    }
    final List<String>? names = columns;
    if (names == null) {
      throw FormatException('$path:${i + 1}: a line comes before the "# columns:" line');
    }
    final List<String> fields = line.split('\t');
    if (fields.length != names.length) {
      throw FormatException(
          '$path:${i + 1}: has ${fields.length} fields, the columns name ${names.length}');
    }
    rows.add(<String, String>{
      for (int c = 0; c < names.length; c++) names[c]: fields[c],
    });
  }
  if (columns == null) {
    throw FormatException('$path: has no "# columns:" line');
  }
  return rows;
}

/// The file a cell ships: the `value` column of the first line whose mapped
/// columns equal the cell's values. Null when no line matches, so the cell
/// ships no file the table names. [valueOf] gives the cell's value for a factor.
String? shippedFileOf(
  ArtifactSource source,
  List<Map<String, String>> table,
  String Function(String factor) valueOf,
) {
  for (final Map<String, String> row in table) {
    final bool matches = source.at.entries.every(
      (MapEntry<String, String> entry) => row[entry.value] == valueOf(entry.key),
    );
    if (matches) {
      return row[source.value];
    }
  }
  return null;
}
