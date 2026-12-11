// The suite of tool/ci/check_phone_browser.sh: it passes in any browser, and
// prints the browser's own name for itself, which the check reads to know
// that the phone's browser ran it and not a browser of the machine.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';

@JS('navigator.userAgent')
external String get _userAgent;

void main() {
  test('the suite runs in the browser the test program opened', () {
    print('phone-browser-ua: $_userAgent');
    expect(_userAgent, isNotEmpty);
  });
}
