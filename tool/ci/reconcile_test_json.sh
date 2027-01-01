#!/usr/bin/env bash
# Judges a test run by its JSON reports alone: a test that did not run to its end is red.
#
# The Android emulator's rows use it (teardown_watchdog.sh): a hung teardown there is
# ended from outside, so the run needs a verdict of its own beside its exit code.
#
# A report is what `dart test` and `flutter test` write with
# `--file-reporter json:<file>`. It is green when all of this holds:
#   - each test that started has a result, and the result is "success" (a skipped test's is)
#   - no test failed after it had finished: that comes as an error after its result
#   - each suite ran as many tests as its root group counts (testCount), and each suite
#     the run was asked for (allSuites) is in the report. A run cut off between two
#     tests is red by this. Only a run that says it ended well (`done` with success) may
#     hold a suite with no test, which a name filter leaves
#   - `done`, when it is there, says success. It may be missing: a teardown that hung
#     before it was ended kept it back, and the counts above prove the tests
#
# The console proves nothing, so it is not read. When the connection to a test's program
# is lost, the test program ends each test that is left, without running it and without an
# error. Its console reporter prints a tick for a test with no error, and its summary counts
# them no more; the JSON says "error", since the test was still active. Such a test is
# listed as cut off.
#
# Usage:  reconcile_test_json.sh <report.json>...
#         Every report is judged and printed; one that is missing or red fails the run.
# Exit:   0 = each report is green
#         1 = a failed, cut off or missing test, or a run that did not end well
#         2 = no usable report (missing, empty, or no test ran)
#         3 = a report that cannot be read: a broken line, or two runs in one file
#         With several reports, the first status that is not 0.
set -uo pipefail

[ $# -gt 0 ] || { echo "usage: reconcile_test_json.sh <report.json>..." >&2; exit 2; }

judge() {
  python3 -I - "$1" << 'PY'
import json
import sys

path = sys.argv[1]
say = lambda text: print(text, flush=True)
say(f'── test report {path} ──')


def red(status, text):
    say(f'❌ {text}')
    sys.exit(status)


try:
    with open(path, encoding='utf-8', errors='replace') as opened:
        lines = opened.read().split('\n')
except OSError as error:
    red(2, f'no test report at {path!r} ({error.strerror}): the run cannot be confirmed')
if not any(line.strip() for line in lines):
    red(2, f'the test report {path!r} is empty: the run cannot be confirmed')

tests, results, counts, ran = {}, {}, {}, {}
suites, with_group, errors, late = {}, set(), set(), []
asked = ended = None
runs = 0
for number, line in enumerate(lines, 1):
    # A line that is no object belongs to another program that wrote to the file.
    if not line.startswith('{'):
        continue
    try:
        event = json.loads(line)
        kind = event.get('type')
        if kind == 'start':
            runs += 1
        elif kind == 'allSuites':
            asked = event['count']
        elif kind == 'suite':
            suites[event['suite']['id']] = str(event['suite'].get('path') or '?').replace('\r', ' ').replace('\n', ' ')
        elif kind == 'group':
            group = event['group']
            if group['parentID'] is None:
                counts[group['id']] = (group['testCount'], group['suiteID'])
                with_group.add(group['suiteID'])
        elif kind == 'testStart':
            test = event['test']
            tests[test['id']] = (test['name'], test['groupIDs'])
        elif kind == 'error':
            errors.add(event['testID'])
            if event['testID'] in results:
                late.append(event['testID'])
        elif kind == 'testDone':
            results[event['testID']] = event['result']
            groups = tests[event['testID']][1]
            # Hidden: a file's loading, and a setUpAll or tearDownAll that passed.
            if groups and not event['hidden'] and event['result'] == 'success':
                ran[groups[0]] = ran.get(groups[0], 0) + 1
        elif kind == 'done':
            ended = event['success'] is True
    except (ValueError, KeyError, TypeError, AttributeError) as error:
        red(3, f'line {number} of the report cannot be read ({type(error).__name__}: {error}); '
               'the report is cut, or the reporter writes another format')
if runs > 1:
    red(3, f'the report holds {runs} runs; give each run a report of its own')

# A name is the package's own word: a new line in it would start a line of the log.
oneline = lambda text: str(text).replace('\r', ' ').replace('\n', ' ')
name = lambda test: oneline(tests[test][0])
failed = [t for t in tests if t in results and results[t] != 'success' and t in errors]
cut = [t for t in tests if t in results and results[t] != 'success' and t not in errors]
open_ = [t for t in tests if t not in results]
passed = sum(ran.values())
say(f'started={len(tests)} finished={len(results)} passed_or_skipped={passed} failed={len(failed)} '
    f'cut_off={len(cut)} no_result={len(open_)} '
    f'suites={len(suites)}/{"?" if asked is None else asked} '
    f'done={"absent" if ended is None else "ok" if ended else "fail"}')

faults = []


def listed(title, some):
    if some:
        faults.append(title)
        say(f'❌ {len(some)} {title}:')
        for test in some[:200]:
            say(f'   #{test} {name(test)}')
        if len(some) > 200:
            say(f'   … and {len(some) - 200} more')


listed('failed', failed)
listed('cut off, with no result of their own: the connection to them was lost', cut)
listed('started and never finished', open_)
listed('failed after they had finished', list(dict.fromkeys(late)))
for group, (count, suite) in counts.items():
    if ran.get(group, 0) < count and not any(tests[t][1][:1] == [group] for t in failed + cut + open_):
        faults.append('missing')
        say(f'❌ {suites.get(suite, "?")}: {ran.get(group, 0)} of its {count} tests ran')
if not ended:
    if asked is None:
        faults.append('suites')
        say('❌ the report ends before it says how many suites the run has')
    elif len(suites) < asked:
        faults.append('suites')
        say(f'❌ {asked - len(suites)} of the {asked} suites never began')
    for suite in suites:
        if suite not in with_group:
            faults.append('suites')
            say(f'❌ {suites[suite]}: no test of it ran')
if ended is False:
    faults.append('done')
    say('❌ the test program itself says that the run did not end well')
if faults:
    sys.exit(1)
if not passed:
    red(2, 'the report holds no test that ran')
say(f'🎉 {passed} tests passed or were skipped, all that the report counts')
PY
}

status=0
for report in "$@"; do
  one=0
  judge "$report" || one=$?
  [ "$status" != 0 ] || status="$one"
done
exit "$status"  # passes: the verdict of every report
