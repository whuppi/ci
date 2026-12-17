@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:support_matrix/src/calls.dart';
import 'helpers.dart';

/// The call lines of a scan's stdout, each with its newline: the fact lines are not calls.
String callLinesOf(Object? out) => '$out'
    .split('\n')
    .where((String l) => l.isNotEmpty && !isFactLine(l))
    .map((String l) => '$l\n')
    .join();

Future<ProcessResult> scan(List<String> folders, String cwd) =>
    Process.run(
      Platform.resolvedExecutable,
      <String>[scannerSnapshot(), ...folders],
      workingDirectory: cwd,
    );

/// A small package of its own in a temporary folder: the stub of
/// `package:web` of the fixtures, and `lib/s.dart` holding [body] after the
/// three imports a seam file has.
Directory smallPackage(String body) {
  final Directory dir = Directory.systemTemp.createTempSync('support_small_');
  copyTree(Directory('$fixtureDir/stubs'), Directory('${dir.path}/stubs'));
  writePackageConfig(dir);
  File('${dir.path}/lib/s.dart')
    ..createSync(recursive: true)
    ..writeAsStringSync('''
import 'dart:ffi';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

$body
''');
  return dir;
}

/// One scanner line kind: the source that makes it and the lines it prints.
class Case {
  const Case(this.name, this.body, this.expected);

  final String name;
  final String body;
  final List<String> expected;
}

const List<Case> cases = <Case>[
  Case('type', 'void f(web.URL url) {}', <String>['web type URL']),
  Case(
    'construct',
    'Object f() => web.IDBTransactionOptions();',
    <String>['web construct IDBTransactionOptions', 'web type IDBTransactionOptions'],
  ),
  Case(
    'setter',
    'void f(web.IDBRequest r, JSFunction c) { r.onsuccess = c; }',
    <String>['web setter IDBRequest.onsuccess', 'web type IDBRequest'],
  ),
  Case(
    'static',
    'void f(JSObject o) { web.URL.createObjectURL(o); }',
    <String>['web static URL.createObjectURL', 'web type URL'],
  ),
  Case(
    'member: a method, a getter and a name that ends in an underscore',
    'void f(web.IDBFactory a, web.IDBRequest b, web.IDBCursor c) {'
        ' a.databases(); b.result; c.continue_(); }',
    <String>[
      'web member IDBCursor.continue_',
      'web member IDBFactory.databases',
      'web member IDBRequest.result',
      'web type IDBCursor',
      'web type IDBFactory',
      'web type IDBRequest',
    ],
  ),
  Case(
    'argument: of a constructor that is itself an argument of a web method',
    'void f(web.IDBDatabase d) {'
        " d.transaction('s'.toJS, 'readwrite',"
        " web.IDBTransactionOptions(durability: 'strict')); }",
    <String>[
      'web argument IDBTransactionOptions.durability IDBDatabase.transaction',
      'web construct IDBTransactionOptions',
      'web member IDBDatabase.transaction',
      'web type IDBDatabase',
      'web type IDBTransactionOptions',
    ],
  ),
  Case(
    'argument: of a constructor that is no argument of a web method',
    "Object f() => web.IDBTransactionOptions(durability: 'strict');",
    <String>[
      'web argument IDBTransactionOptions.durability -',
      'web construct IDBTransactionOptions',
      'web type IDBTransactionOptions',
    ],
  ),
  Case(
    'name: a string literal, and a literal with toJS',
    "void f() { globalContext.has('a'); globalContext.getProperty<JSAny?>('b'.toJS); }",
    <String>['web name a', 'web name b'],
  ),
  Case(
    'name: a text that is not a literal',
    'void f(String n) { globalContext.has(n); globalContext.getProperty<JSAny?>(n.toJS); }',
    <String>['web name ?'],
  ),
  Case(
    'native symbol: a string literal',
    'void f(DynamicLibrary l) { l.lookup<NativeFunction<Void Function()>>("a");'
        ' l.lookupFunction<Void Function(), void Function()>("b"); }',
    <String>['native symbol a', 'native symbol b'],
  ),
  Case(
    'native symbol: a text that is not a literal',
    'void f(DynamicLibrary l, String n) { l.lookup<NativeFunction<Void Function()>>(n); }',
    <String>['native symbol ?'],
  ),
  Case(
    'a formal parameter is no line',
    'int f(int a, {int b = 1}) => a + b;',
    <String>[],
  ),
];

void main() {
  test('on the fixtures it prints the golden calls', () async {
    final Directory dir = scanCopy();
    final ProcessResult result =
        await scan(<String>['lib/src/web', 'lib/src/os'], dir.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(callLinesOf(result.stdout), golden('calls'));
  });

  test('on the fixtures it prints the native calls by file, the imports and the uses', () async {
    final Directory dir = scanCopy();
    final ProcessResult result =
        await scan(<String>['lib/src/web', 'lib/src/os'], dir.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final List<String> facts = '${result.stdout}'
        .split('\n')
        .where((String l) => isFactLine(l))
        .toList();
    expect(facts, contains('native-at\tfsync\tlib/src/os/flush.dart'));
    expect(facts, contains('file\tlib/src/os/flush.dart'));
  });

  test('a folder that does not exist exits 2 with a message', () async {
    final Directory dir = scanCopy();
    final ProcessResult result = await scan(<String>['lib/nowhere'], dir.path);
    expect(result.exitCode, 2);
    expect(result.stderr, contains('lib/nowhere'));
  });

  group('one line kind at a time', () {
    for (final Case c in cases) {
      test(c.name, () async {
        final Directory dir = smallPackage(c.body);
        addTearDown(() => dir.deleteSync(recursive: true));
        final ProcessResult result = await scan(<String>['lib'], dir.path);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(
          callLinesOf(result.stdout).split('\n').where((String l) => l.isNotEmpty).toList(),
          c.expected,
        );
      });
    }
  });
}
