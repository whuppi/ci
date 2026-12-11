import 'package:test/test.dart';

import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// [top] followed by a small model.
String modelWith(String top) =>
    '$top\n${smallModel(rows: <String>[smallRow('a1', 'b1', 'c1')])}';

void expectPath(String yaml, String path) {
  expect(
    () => parseModel(yaml),
    throwsA(isA<FormatException>().having(
      (FormatException e) => e.message,
      'message',
      startsWith(path),
    )),
    reason: 'path $path',
  );
}

void main() {
  group('the new keys', () {
    test('a full set of them is read', () {
      final Model model = parseModel(modelWith('''
ranges:
  chrome: { tracks: bcd/chrome, arch: x, floor: "80", why: "the oldest build we run" }
  android: { stated: "24 to 37", arch: x, source: s, tracks: native/android }
seams:
  web: [lib/web]
  native: [lib/os, lib/os2]
source: [lib, tool]
names:
  navigator: Navigator
  locks: Navigator.locks
  Object: builtin
exceptions:
  - { call: [X.*, Y.m], how: detected, variant: a1, why: fine }
  - { call: Z, how: ignored, why: fine }'''));
      expect(model.ranges['chrome']!.tracks, 'bcd/chrome');
      expect(model.ranges['chrome']!.floor, '80');
      expect(model.ranges['chrome']!.why, 'the oldest build we run');
      expect(model.ranges['chrome']!.computed, isTrue);
      expect(model.ranges['android']!.computed, isFalse);
      expect(model.ranges['android']!.floor, isNull);
      expect(model.seams!.web, <String>['lib/web']);
      expect(model.seams!.native, <String>['lib/os', 'lib/os2']);
      expect(model.source, <String>['lib', 'tool']);
      expect(model.names['locks'], 'Navigator.locks');
      expect(model.exceptions.first.calls, <String>['X.*', 'Y.m']);
      expect(model.exceptions.first.how, ExceptionHow.detected);
      expect(model.exceptions.first.variant, 'a1');
      expect(model.exceptions.last.variant, isNull);
    });

    test('the defaults: no seams, source is lib, nothing else', () {
      final Model model = parseModel(modelWith(''));
      expect(model.seams, isNull);
      expect(model.source, <String>['lib']);
      expect(model.names, isEmpty);
      expect(model.exceptions, isEmpty);
    });

    test('a number floor is read as text', () {
      final Model model = parseModel(modelWith(
          'ranges:\n  c: { tracks: bcd/chrome, floor: 80.5, why: w }'));
      expect(model.ranges['c']!.floor, '80.5');
    });
  });

  group('each wrong shape names its path', () {
    test('tracks', () {
      expectPath(modelWith('ranges:\n  c: { stated: "1", arch: x, source: s, tracks: web/chrome }'),
          'ranges.c.tracks');
      expectPath(modelWith('ranges:\n  c: { stated: "1", arch: x, source: s, tracks: bcd }'),
          'ranges.c.tracks');
      expectPath(modelWith('ranges:\n  c: { flutter: Chrome, tracks: 3 }'), 'ranges.c.tracks');
    });

    test('floor', () {
      expectPath(modelWith('ranges:\n  c: { tracks: bcd/chrome, floor: "new", why: w }'),
          'ranges.c.floor');
      expectPath(modelWith('ranges:\n  c: { tracks: bcd/chrome, floor: [1], why: w }'),
          'ranges.c.floor');
      expectPath(modelWith('ranges:\n  c: { flutter: Chrome, floor: "80" }'), 'ranges.c.floor');
      expectPath(modelWith('ranges:\n  c: { stated: "1", arch: x, source: s, floor: "80" }'),
          'ranges.c.floor');
    });

    test('a key a range does not have', () {
      expectPath(modelWith('ranges:\n  c: { flutter: Chrome, source: s }'), 'ranges.c.source');
    });

    test('seams', () {
      expectPath(modelWith('seams: [lib]'), 'seams');
      expectPath(modelWith('seams: { ios: [lib] }'), 'seams.ios');
      expectPath(modelWith('seams: { web: lib }'), 'seams.web');
      expectPath(modelWith('seams: { web: [""] }'), 'seams.web[0]');
    });

    test('source', () {
      expectPath(modelWith('source: lib'), 'source');
      expectPath(modelWith('source: [" "]'), 'source[0]');
    });

    test('names', () {
      expectPath(modelWith('names: [a]'), 'names');
      expectPath(modelWith('names: { a: "two words" }'), 'names.a');
      expectPath(modelWith('names: { a: A.b.c }'), 'names.a');
    });

    test('exceptions', () {
      expectPath(modelWith('exceptions: x'), 'exceptions');
      expectPath(modelWith('exceptions: [{ how: ignored, why: w }]'), 'exceptions[0].call');
      expectPath(modelWith('exceptions: [{ call: [], how: ignored, why: w }]'), 'exceptions[0].call');
      expectPath(modelWith('exceptions: [{ call: "A.*.c", how: ignored, why: w }]'),
          'exceptions[0].call');
      expectPath(modelWith('exceptions: [{ call: "A..c", how: ignored, why: w }]'),
          'exceptions[0].call');
      expectPath(modelWith('exceptions: [{ call: "A.b-c", how: ignored, why: w }]'),
          'exceptions[0].call');
      expectPath(modelWith('exceptions: [{ call: A, why: w }]'), 'exceptions[0].how');
      expectPath(modelWith('exceptions: [{ call: A, how: skipped, why: w }]'), 'exceptions[0].how');
      expectPath(modelWith('exceptions: [{ call: A, how: detected, why: w }]'),
          'exceptions[0].variant');
      expectPath(modelWith('exceptions: [{ call: A, how: detected, variant: nope, why: w }]'),
          'exceptions[0].variant');
      expectPath(modelWith('exceptions: [{ call: A, how: ignored, variant: a1, why: w }]'),
          'exceptions[0].variant');
      expectPath(modelWith('exceptions: [{ call: A, how: ignored }]'), 'exceptions[0].why');
      expectPath(modelWith('exceptions: [{ call: A, how: ignored, why: w, extra: 1 }]'),
          'exceptions[0].extra');
    });
  });
}
