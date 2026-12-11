@TestOn('browser')
library;

import 'package:test/test.dart';

import 'fixtures/golden/support_probe.g.dart';

/// A hand-made probe record for [owner] and [property].
Probe probeOf(String owner, String property) =>
    (call: 'hand-made', owner: owner, property: property, excepted: false);

void main() {
  test('the browser has every call that no exception covers', () {
    expect(missingCalls(), isEmpty);
  });

  test('ask tells a missing name from an unknown owner and a present name', () {
    expect(ask(probeOf('IDBFactory.prototype', 'noSuchThing')), Presence.missing);
    expect(ask(probeOf('NoSuchInterface.prototype', 'a')), Presence.unknown);
    expect(ask(probeOf('', 'NoSuchInterface')), Presence.missing);
    expect(ask(probeOf('Window.prototype', 'indexedDB')), Presence.present);
    expect(ask(probeOf('URL', 'createObjectURL')), Presence.present);
  });

  test('the report of this browser is empty', () {
    expect(probeReport(), isEmpty);
  });
}
