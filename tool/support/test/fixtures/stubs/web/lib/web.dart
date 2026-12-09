// A stand-in for package:web, small enough to read: the scanner keys on the
// library's URI, so the fixture needs no download.
import 'dart:js_interop';

extension type IDBFactory._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> databases();
  external IDBOpenDBRequest open(String name);
}
extension type IDBRequest._(JSObject _) implements JSObject {
  external set onsuccess(JSFunction? value);
  external JSAny? get result;
}
extension type IDBOpenDBRequest._(JSObject _) implements IDBRequest, JSObject {}
extension type IDBDatabase._(JSObject _) implements JSObject {
  external IDBTransaction transaction(
    JSAny names, [
    String mode,
    IDBTransactionOptions options,
  ]);
}
extension type IDBTransaction._(JSObject _) implements JSObject {}
extension type IDBTransactionOptions._(JSObject _) implements JSObject {
  external factory IDBTransactionOptions({String durability});
}
extension type IDBCursor._(JSObject _) implements JSObject {
  @JS('continue')
  external void continue_();
}
extension type LockManager._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> request(String name, JSFunction callback);
}
extension type URL._(JSObject _) implements JSObject {
  external static String createObjectURL(JSObject obj);
}
