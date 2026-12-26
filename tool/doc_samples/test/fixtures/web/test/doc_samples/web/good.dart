import 'dart:js_interop';

@JS()
external void show(JSString jar);

void good() => show('plum jam'.toJS);
