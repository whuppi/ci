import 'package:support_matrix/src/markdown.dart';
import 'package:support_matrix/src/model.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  test('the document names a lock only when the model has a lock key', () {
    final String withLock = fixture('support.yaml');
    final String withoutLock =
        withLock.replaceFirst(RegExp(r'^lock: .*\n', multiLine: true), '');
    expect(withoutLock, isNot(contains('\nlock:')));

    final String bare = renderDoc(
      parseModel(withoutLock),
      null,
      const [],
      const [],
      const [],
    );
    expect(bare.split('\n').first, isNot(contains('support.lock.json')),
        reason: 'a model with no lock key names no lock in the banner');

    final String named = renderDoc(
      parseModel(withLock),
      fixtureLock(),
      const [],
      const [],
      const [],
    );
    expect(named.split('\n').first, contains('support.lock.json'),
        reason: 'a model with a lock key names its lock in the banner');
  });
}
