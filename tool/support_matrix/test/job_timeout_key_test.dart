import 'package:test/test.dart';

import 'package:support_matrix/src/files.dart';

/// A workflow with a job that sets its timeout_minutes from the row and one that
/// does not; each holds a generated `matrix-` block.
const String workflow = r'''
name: example
jobs:
  with-key:
    runs-on: ubuntu-24.04
    timeout-minutes: ${{ matrix.timeout_minutes }}
    strategy:
      matrix:
        include:
          # support:begin matrix-base
          # support:end matrix-base
  without-key:
    runs-on: ubuntu-24.04
    steps:
      - run: echo
        timeout-minutes: ${{ matrix.timeout_minutes }}
    strategy:
      matrix:
        include:
          # support:begin matrix-base-one-at-a-time
          # support:end matrix-base-one-at-a-time
''';

void main() {
  test('a matrix block whose job never reads matrix.timeout_minutes is named', () {
    expect(matrixBlocksWithoutTimeout(workflow),
        <String>['matrix-base-one-at-a-time']);
  });

  test('a step-level timeout_minutes does not count for the job', () {
    expect(
      matrixBlocksWithoutTimeout(workflow.replaceFirst(
          '    timeout-minutes: \${{ matrix.timeout_minutes }}\n', '')),
      <String>['matrix-base', 'matrix-base-one-at-a-time'],
    );
  });

  test('a workflow with every job keyed names nothing', () {
    expect(
      matrixBlocksWithoutTimeout(workflow.replaceFirst(
          '    runs-on: ubuntu-24.04\n    steps:',
          '    runs-on: ubuntu-24.04\n    timeout-minutes: \${{ matrix.timeout_minutes }}\n    steps:')),
      isEmpty,
    );
  });
}
