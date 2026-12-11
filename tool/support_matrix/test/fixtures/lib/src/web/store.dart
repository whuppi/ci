import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Touches the browser in every way the scanner must see.
void run(
  web.IDBFactory factory,
  web.IDBDatabase db,
  web.IDBCursor cursor,
  web.LockManager? locks,
  JSFunction callback,
  JSObject blob,
) {
  factory.databases();
  final web.IDBOpenDBRequest request = factory.open('a');
  request.onsuccess = callback;
  request.result;
  db.transaction(
    's'.toJS,
    'readwrite',
    web.IDBTransactionOptions(durability: 'strict'),
  );
  cursor.continue_();
  if (globalContext.has('navigator')) {
    globalContext
        .getProperty<JSObject>('navigator'.toJS)
        .getProperty<JSAny?>('locks'.toJS);
  }
  locks?.request('n', callback);
  web.URL.createObjectURL(blob);
}
