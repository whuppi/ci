// web_report_check.dart: the check of a browser test row, shared verbatim.
//
// Canonical: whuppi/ci/tool/web_report_check.dart; a package's copy is taken from the tag it pins
// verbatim into each consumer's tool/. Edit the canonical + re-stamp, never
// a stamped copy. pr-checks fails a consumer PR whose stamped copy drifted.
//
// Fails a web test row that proved nothing in its browser.
//
// `dart test` exits 0 when every test was skipped and when a platform
// selector left the suite empty, so a browser row can end green having run
// nothing. This reads the run's JSON report and fails unless every suite ran
// on the browser the row names and at least one test really ran and passed.
// It prints what was skipped and why, so the log of each row says what that
// browser did not run.
//
// Usage: dart tool/web_report_check.dart <report.json> <browser>
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln('usage: web_report_check.dart <report.json> <browser>');
    exit(2);
  }
  final file = File(args[0]);
  final browser = args[1];
  if (!file.existsSync()) {
    _fail('no report at ${args[0]}: the tests did not run');
  }

  final platforms = <String>{};
  final groupReasons = <int, String>{};
  final skipReasons = <int, String>{};
  final skippedBy = <String, int>{};
  var passed = 0;
  var failed = 0;
  for (final line in file.readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final event = jsonDecode(line) as Map<String, dynamic>;
    switch (event['type']) {
      case 'suite':
        platforms.add(
          (event['suite'] as Map<String, dynamic>)['platform'] as String,
        );
      case 'group':
        final group = event['group'] as Map<String, dynamic>;
        final reason = _reason(group);
        if (reason != null) groupReasons[group['id'] as int] = reason;
      case 'testStart':
        final test = event['test'] as Map<String, dynamic>;
        var reason = _reason(test);
        for (final id in (test['groupIDs'] as List).cast<int>()) {
          reason ??= groupReasons[id];
        }
        skipReasons[test['id'] as int] = reason ?? 'no reason given';
      case 'print':
        // A test that skips itself at run time says why in a message.
        if (event['messageType'] == 'skip') {
          skipReasons[event['testID'] as int] = (event['message'] as String)
              .replaceFirst(RegExp(r'^Skip: '), '');
        }
      case 'testDone':
        if (event['hidden'] == true) continue;
        if (event['skipped'] == true) {
          final reason =
              skipReasons[event['testID'] as int] ?? 'no reason given';
          skippedBy[reason] = (skippedBy[reason] ?? 0) + 1;
        } else if (event['result'] == 'success') {
          passed++;
        } else {
          failed++;
        }
    }
  }

  final skipped = skippedBy.values.fold(0, (a, b) => a + b);
  stdout.writeln('$browser: $passed passed, $failed failed, $skipped skipped');
  for (final entry in skippedBy.entries) {
    stdout.writeln('  skipped ${entry.value}: ${entry.key}');
  }
  if (platforms.isEmpty) _fail('the report holds no suite');
  if (platforms.length != 1 || platforms.single != browser) {
    _fail(
      'the suites ran on ${platforms.join(', ')}, and this row is for $browser',
    );
  }
  if (passed == 0) _fail('no test ran and passed in $browser');
  if (failed > 0) _fail('$failed test(s) failed in $browser');
}

/// The reason a test or group gives for being skipped, or null when it is not.
String? _reason(Map<String, dynamic> entry) {
  final metadata = entry['metadata'] as Map<String, dynamic>;
  if (metadata['skip'] != true) return null;
  return (metadata['skipReason'] as String?) ?? 'no reason given';
}

Never _fail(String message) {
  stderr.writeln('web_report_check: $message');
  exit(1);
}
