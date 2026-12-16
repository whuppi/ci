@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

/// A model with two computed ranges on Chrome: [w] needs a feature, [v] none.
Model featuresModel() => parseModel('''
lock: tool/support.lock.json
ranges:
  w: { tracks: bcd/chrome, arch: "JavaScript, WebAssembly", needs_features: [feat.x] }
  v: { tracks: bcd/chrome, arch: "JavaScript" }
${smallModel()}''');

/// Compat data where `feat.x` arrived in Chrome 120.
Map<String, Object?> featureData() => <String, Object?>{
      'feat': <String, Object?>{
        'x': <String, Object?>{
          '__compat': <String, Object?>{
            'support': <String, Object?>{
              'chrome': <String, Object?>{'version_added': '120'},
            },
          },
        },
      },
    };

void main() {
  group('needs_features', () {
    test('a feature raises its own range\'s floor and no other range\'s', () {
      final Model model = featuresModel();
      final List<Problem> problems = <Problem>[];
      final Lock lock = Lock(
        'ref',
        const <String, Map<String, String>>{},
        <String, RangeFacts>{
          'w': RangeFacts(
            phrase: '',
            arch: 'JavaScript, WebAssembly',
            features: featureVersions(model.ranges['w']!, 'w', featureData(), problems),
          ),
          'v': const RangeFacts(phrase: '', arch: 'JavaScript'),
        },
      );
      expect(problems, isEmpty);
      expect(effectiveFloor(model, lock, 'w'), '120');
      expect(effectiveFloor(model, lock, 'v'), isNull);
    });

    test('a feature the data lacks is a no-data problem of its range', () {
      final Model model = featuresModel();
      final List<Problem> problems = <Problem>[];
      featureVersions(model.ranges['w']!, 'w', <String, Object?>{}, problems);
      expect(<String>[for (final Problem p in problems) p.kind], <String>['no-data']);
    });

    test('an empty list, a key with a space and a repeated key are refused', () {
      for (final (String ranges, String message) in <(String, String)>[
        ('  w: { tracks: bcd/chrome, needs_features: [] }',
            'ranges.w.needs_features: needs a non-empty list of compat keys'),
        ('  w: { tracks: bcd/chrome, needs_features: [a b] }',
            'ranges.w.needs_features[0]: "a b" is not a compat key'),
        ('  w: { tracks: bcd/chrome, needs_features: [a, a] }',
            'ranges.w.needs_features[1]: "a" is listed twice'),
      ]) {
        expect(
          () => parseModel('lock: tool/support.lock.json\nranges:\n$ranges\n${smallModel()}'),
          throwsA(isA<FormatException>()
              .having((FormatException e) => e.message, 'message', message)),
        );
      }
    });
  });
}
