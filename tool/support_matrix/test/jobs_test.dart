import 'package:test/test.dart';

import 'package:support_matrix/src/jobs.dart';
import 'package:support_matrix/src/types.dart';

void main() {
  test('a rows job says why it holds its permissions and looks its runner up', () {
    const RowJob job = RowJob(
      id: 'rows-base-packages-write',
      rowClass: RowClass.base,
      grant: <String, String>{'packages': 'write'},
      waitsFor: <String>[],
      oneAtATime: false,
      rows: <RunRow>[],
      grantWhy: 'it writes the registry cache with the workflow token',
    );
    final String text = rowJobsText(<RowJob>[job], 'steps: []\n');
    expect(
      text,
      contains('    permissions:  # reads the checkout the row runs in; '
          'it writes the registry cache with the workflow token\n'),
    );
    expect(
      text,
      contains('    runs-on: \${{ fromJSON(needs.plan.outputs.runners)[matrix.runner] }}\n'),
    );
    expect(text, isNot(contains('|| matrix.runner')));
  });
}
