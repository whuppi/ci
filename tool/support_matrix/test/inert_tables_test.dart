import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/tables.dart';
import 'package:test/test.dart';

const String levels = '# columns: level walk\n15.2\t15\n15.4\t15\n';

const String model = '''
runners:
  m1: { label: mac, at: { where: linux } }
checks:
  t: { kind: capability, label: Phone, world: w, timeout: 20 }
worlds:
  w:
    view: [where]
    factors:
      check: { from: check }
      where: { from: runner, values: [linux] }
      level:
        arg: LEVELS
        values_from:
          file: levels.txt
          value: level
          walk_by: walk
          walk_label: "Runtimes {walk}"
rows:
  - { cell: w/t/linux/*, runner: m1 }
inert: ["*.md", "docs/*"]
''';

void main() {
  test('a model with inert and a values_from table keeps its inert list when the tables expand', () {
    final Expanded expanded =
        expandTables(parseModel(model), readFile: (String path) => levels);
    expect(expanded.model.inert, <String>['*.md', 'docs/*']);
  });
}
