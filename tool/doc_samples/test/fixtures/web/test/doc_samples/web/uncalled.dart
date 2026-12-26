import 'dart:js_interop';

@JS()
external void showDate(DateTime date);

void nothingCallsThis() => showDate(DateTime(2026));
