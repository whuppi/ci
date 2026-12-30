/// The words of the support table: a system's name, number and year, a browser's
/// year, the line an ending architecture gets, and what stops each.
library;

import 'package:test/test.dart';

import 'package:support_matrix/src/lock.dart';
import 'package:support_matrix/src/model.dart';
import 'package:support_matrix/src/releases.dart';
import 'package:support_matrix/src/types.dart';
import 'helpers.dart';

final SystemReleases table = systemReleasesOfTool('.');

const Map<String, Map<String, String>> _cards = <String, Map<String, String>>{
  'Android': <String, String>{'supported': '24 to 37', 'arch': 'x64, Arm64'},
  'macOS': <String, String>{'supported': 'Monterey (12) to Golden Gate (27)', 'arch': 'x64, Arm64'},
  'Ubuntu': <String, String>{'supported': '20.04 LTS to 24.04 LTS', 'arch': 'x64'},
};

/// The lines of one claim on the range [range], each `arch: oldest .. newest`, then each
/// problem, led by `! `. [facts] changes the lock's facts of the range.
List<String> lines(String range,
    {RangeFacts Function(RangeFacts)? facts,
    Map<String, String>? sources,
    Map<String, Map<String, String>> cards = _cards}) {
  final Model model =
      parseModel('ranges:\n  r: $range\nclaims:\n  - { target: T, range: r }\n${smallModel()}');
  final Lock built = buildLock(model, cards, 'abc');
  final Lock lock = Lock('abc', cards,
      <String, RangeFacts>{'r': (facts ?? (RangeFacts f) => f)(built.ranges['r']!)},
      sources: sources);
  final List<Problem> problems = <Problem>[];
  return <String>[
    for (final SupportedLine line in supportedLines(model, lock, table, problems))
      '${line.arch}: ${line.oldest} .. ${line.newest}',
    for (final Problem p in problems) '! ${p.kind}: ${p.message}',
  ];
}

void main() {
  group('a system', () {
    test('has its name, its number and its year', () {
      expect(lines('{ flutter: Android, tracks: native/android }'),
          <String>['x64, Arm64: 7.0, API 24 (2016) .. 17, API 37 (2026)']);
    });
    test('gets a line of its own for an architecture that ends', () {
      expect(lines('{ flutter: macOS, tracks: native/macos }'), <String>[
          'Arm64: Monterey 12 (2021) .. Golden Gate 27 (2026)',
          'x64: Monterey 12 (2021) .. Tahoe 26 (2025)',
        ]);
    });
    test('has one line when the architecture ends after the newest of the claim', () {
      expect(lines('{ stated: "13 to 26", arch: "x64, Arm64", source: s, releases: macos }'),
          <String>['x64, Arm64: Ventura 13 (2022) .. Tahoe 26 (2025)']);
    });
    test('has the line of the end alone when it is stated for that architecture', () {
      expect(lines('{ stated: "12 to 27", arch: x64, source: s, releases: macos }'),
          <String>['x64: Monterey 12 (2021) .. Tahoe 26 (2025)']);
    });
    test('names the distributions that carry a C library', () {
      expect(
          lines('{ stated: "glibc 2.28 and newer", arch: x64, source: s, tracks: native/linux }'),
          <String>['x64: glibc 2.28 (2018): Debian 10, RHEL 8, Ubuntu 20.04 .. newest']);
    });
    test('that the table has no row for is a problem, and its number stands', () {
      final List<String> got = lines(
          '{ flutter: Android, tracks: native/android }',
          cards: <String, Map<String, String>>{
            'Android': <String, String>{'supported': '24 to 38', 'arch': 'Arm64'},
          });
      expect(got.first, 'Arm64: 7.0, API 24 (2016) .. 38');
      expect(got, hasLength(2));
      expect(got.last, startsWith('! unknown-release: claim T: '));
      expect(got.last, endsWith('has no row for android 38'));
    });
    test('that no range names keeps the words of the maker', () {
      expect(lines('{ flutter: macOS }'),
          <String>['x64, Arm64: Monterey (12) .. Golden Gate (27)']);
      expect(lines('{ flutter: Ubuntu }'), <String>['x64: 20.04 LTS .. 24.04 LTS']);
      expect(lines('{ stated: "15, 26, 27", arch: x64, source: s }'),
          <String>['x64: 15 .. 27']);
    });
  });

  group('a browser', () {
    const String chrome = '{ tracks: bcd/chrome, arch: JavaScript, floor: "92", why: w }';
    test('has the year of its floor, and the word for its newest', () {
      expect(
          lines(chrome,
              facts: (RangeFacts f) => f.withReleased(<String, String>{'92': '2021-07-20'})),
          <String>['JavaScript: 92 (2021) .. newest']);
    });
    test('has no year when the data has no date', () {
      expect(
          lines(chrome,
              sources: <String, String>{'bcd': '8'},
              facts: (RangeFacts f) => f.withReleased(<String, String>{'92': ''})),
          <String>['JavaScript: 92 .. newest']);
    });
    test('whose floor moved since the lock was written is stale', () {
      final List<String> got = lines(chrome,
          sources: <String, String>{'bcd': '8'},
          facts: (RangeFacts f) => f.withReleased(<String, String>{'91': '2021-05-25'}));
      expect(got.skip(1),
          <String>['! stale-lock: claim T: the lock has no release date of version 92; run lock']);
    });
  });

  test('the lock keeps the date', () {
    final RangeFacts facts =
        const RangeFacts(phrase: '', arch: 'JavaScript').withReleased(<String, String>{'92': '2021-07-20'});
    final Lock lock = Lock('abc', const <String, Map<String, String>>{}, <String, RangeFacts>{'c': facts});
    expect(decodeLock(encodeLock(lock)).ranges['c']!.released, <String, String>{'92': '2021-07-20'});
  });

  test("a sentence that is gone from Flutter's file is a problem", () {
    final String file = fixture('supported-platforms.md');
    final String gone =
        file.replaceFirst('is the last release for Intel-based Macs', 'was a release');
    final Model macos = parseModel('ranges:\n  r: { flutter: macOS, tracks: native/macos }\n${smallModel()}');
    expect(archEndProblems(macos, table, file), isEmpty);
    expect(archEndProblems(macos, table, gone).single.kind, 'stale-arch-end');
    final Model other = parseModel('ranges:\n  r: { flutter: iOS, tracks: native/ios }\n${smallModel()}');
    expect(archEndProblems(other, table, gone), isEmpty,
        reason: 'a model that does not speak of the system');
  });

  group('the table', () {
    test('names a page and its words in every row, and no page by a branch', () {
      for (final MapEntry<String, List<SystemRelease>> system in table.systems.entries) {
        for (final SystemRelease release in system.value) {
          final String at = '${system.key} ${release.version}';
          expect(release.sources, isNotEmpty, reason: at);
          for (final ReleaseSource source in release.sources) {
            expect(source.page, startsWith('https://'), reason: at);
            expect(source.page, isNot(matches(RegExp(r'/(blob|tree|raw)/(main|master|dev|HEAD)/'))),
                reason: at);
            expect(source.read != null || RegExp(r'/[0-9a-f]{40}/').hasMatch(source.page), isTrue,
                reason: '$at: a page with no commit in its address carries the day it was read');
          }
        }
      }
    });
    test('has the versions in order, and the newest version of each end', () {
      for (final List<SystemRelease> releases in table.systems.values) {
        for (int i = 1; i < releases.length; i++) {
          expect(compareVersions(releases[i - 1].version, releases[i].version), lessThan(0));
          expect(releases[i - 1].year, lessThanOrEqualTo(releases[i].year));
        }
      }
      for (final ArchEnd end in table.archEnds) {
        expect(table.find(end.system, end.newest), isNotNull);
      }
    });
    test('refuses a row with no quote', () {
      expect(
          () => readSystemReleases('systems:\n  a:\n    "1": { says: "1", year: 2020, sources: [ { page: "https://x" } ] }\narch_ends: []\n'),
          throwsFormatException);
    });
  });

  test('a releases key that names no system of the table is a problem', () {
    final List<String> got =
        lines('{ stated: "1 to 2", arch: x64, source: s, releases: beos }');
    expect(got, hasLength(3));
  });
}
