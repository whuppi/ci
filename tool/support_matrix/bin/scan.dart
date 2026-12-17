/// Lists every call the code of some folders makes outside the package: the
/// browser's APIs through `package:web`, the names read through
/// `dart:js_interop_unsafe`, and the symbols looked up through `dart:ffi`.
///
/// `dart scan.dart FOLDER...` resolves every `.dart` file under the folders and
/// prints one line per distinct call, sorted. Exits 0, and 2 with a message
/// when a folder does not exist, a folder has no package configuration, a file
/// does not resolve, or an import, export or part directive does not resolve.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';

/// Scans the folders named on the command line.
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: scan.dart FOLDER...');
    exitCode = 2;
    return;
  }
  // Folders before `--facts` are read for calls and facts; those after it for
  // import edges and files only, so the wall sees every import of a package.
  final int split = args.indexOf('--facts');
  final List<String> folders = <String>[];
  final List<String> factFolders = <String>[];
  final List<String> callArgs = split < 0 ? args : args.sublist(0, split);
  final List<String> factArgs = split < 0 ? const <String>[] : args.sublist(split + 1);
  for (final (List<String> from, List<String> into) in <(List<String>, List<String>)>[
    (callArgs, folders),
    (factArgs, factFolders),
  ]) {
    for (final String arg in from) {
      final Directory dir = Directory(arg);
      if (!dir.existsSync()) {
        stderr.writeln('scan: no such folder: $arg');
        exitCode = 2;
        return;
      }
      into.add(dir.resolveSymbolicLinksSync());
    }
  }
  for (final String folder in <String>[...folders, ...factFolders]) {
    if (_packageConfigOf(folder) == null) {
      stderr.writeln('scan: no $_packageConfig found for $folder or above it: '
          'run `dart pub get` (or `flutter pub get`) first');
      exitCode = 2;
      return;
    }
  }
  final AnalysisContextCollection collection =
      AnalysisContextCollection(includedPaths: <String>[...folders, ...factFolders]);
  final Set<String> calls = <String>{};
  final Set<String> facts = <String>{};
  final List<String> unresolved = <String>[];
  try {
    for (final String folder in <String>[...folders, ...factFolders]) {
      final List<String> files = <String>[
        for (final FileSystemEntity entity
            in Directory(folder).listSync(recursive: true))
          if (entity is File && entity.path.endsWith('.dart')) entity.path,
      ]..sort();
      for (final String path in files) {
        final SomeResolvedUnitResult result = await collection
            .contextFor(path)
            .currentSession
            .getResolvedUnit(path);
        if (result is! ResolvedUnitResult) {
          stderr.writeln('scan: cannot resolve $path');
          exitCode = 2;
          return;
        }
        unresolved.addAll(_unresolvedDirectives(result));
        _importFacts(result, facts);
        if (folders.contains(folder)) {
          result.unit.accept(_Finder(calls, facts, result));
        }
      }
    }
  } finally {
    await collection.dispose();
  }
  if (unresolved.isNotEmpty) {
    stderr.writeln(unresolved.join('\n'));
    exitCode = 2;
    return;
  }
  final List<String> sorted = calls.toList()..sort();
  for (final String call in sorted) {
    stdout.writeln(call);
  }
  final List<String> ordered = facts.toList()..sort();
  for (final String fact in ordered) {
    stdout.writeln(fact);
  }
}

/// The package a library URI belongs to, for a `package:` URI, else null.
String? _packageName(Uri uri) =>
    uri.scheme == 'package' && uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;

/// The path, from the package root, of the library [uri] when it belongs to the
/// package [own]: `lib/src/x.dart` for `package:<own>/src/x.dart`, else null.
String? _pathOf(Uri uri, String own) {
  if (_packageName(uri) != own) {
    return null;
  }
  return 'lib/${uri.pathSegments.skip(1).join('/')}';
}

/// The system a strict platform test names, as a set, or null when the test is not
/// one of the forms the wall reads: `Platform.isX`, or those joined by `||`.
Set<String>? _systemsOf(Expression? test) {
  if (test is ParenthesizedExpression) {
    return _systemsOf(test.expression);
  }
  if (test is PrefixedIdentifier &&
      test.prefix.name == 'Platform' &&
      test.identifier.name.length > 2 &&
      test.identifier.name.startsWith('is')) {
    return <String>{test.identifier.name.substring(2).toLowerCase()};
  }
  if (test is BinaryExpression && test.operator.lexeme == '||') {
    final Set<String>? left = _systemsOf(test.leftOperand);
    final Set<String>? right = _systemsOf(test.rightOperand);
    return left == null || right == null ? null : <String>{...left, ...right};
  }
  return null;
}

/// The systems a reference sits under: `-` for no enclosing guard, `?` for a
/// guard the wall cannot read, else the intersection of the enclosing strict
/// tests, sorted and joined by `,`. A guard counts only in the part it selects.
String _guardOf(AstNode node) {
  Set<String>? systems;
  AstNode child = node;
  for (AstNode? at = node.parent; at != null; child = at, at = at.parent) {
    final Expression? test;
    if (at is IfStatement && identical(child, at.thenStatement)) {
      test = at.expression;
    } else if (at is ConditionalExpression && identical(child, at.thenExpression)) {
      test = at.condition;
    } else {
      continue;
    }
    final Set<String>? here = _systemsOf(test);
    if (here == null) {
      return '?';
    }
    systems = systems == null ? here : systems.intersection(here);
  }
  if (systems == null) {
    return '-';
  }
  return (systems.toList()..sort()).join(',');
}

/// The import and export edges of one unit: `import <from> <to>`, for each
/// directive that names a library of the package.
void _importFacts(ResolvedUnitResult result, Set<String> facts) {
  final Uri own = result.libraryElement.uri;
  final String? name = _packageName(own);
  final String? from = name == null ? null : _pathOf(own, name);
  if (from == null) {
    return;
  }
  facts.add('file\t$from');
  for (final Directive directive in result.unit.directives) {
    final Uri? target = switch (directive) {
      ImportDirective(:final libraryImport?) => libraryImport.importedLibrary?.uri,
      ExportDirective(:final libraryExport?) => libraryExport.exportedLibrary?.uri,
      _ => null,
    };
    final String? to = target == null || name == null ? null : _pathOf(target, name);
    if (to != null) {
      // An export is its own kind: a file may import a narrowed file, never re-export it.
      final String kind = directive is ExportDirective ? 'export' : 'import';
      facts.add('$kind\t$from\t$to');
    }
  }
}

const String _packageConfig = '.dart_tool/package_config.json';

/// The package configuration the analyzer finds for [folder]: the nearest
/// `.dart_tool/package_config.json` in it or a folder above it, or null.
File? _packageConfigOf(String folder) {
  Directory at = Directory(folder);
  while (true) {
    final File file = File('${at.path}/$_packageConfig');
    if (file.existsSync()) {
      return file;
    }
    final Directory parent = at.parent;
    if (parent.path == at.path) {
      return null;
    }
    at = parent;
  }
}

/// One line, `<file>:<line>: cannot resolve '<uri>'`, for each import, export
/// or part directive of [result] that the analyzer reports as unresolvable.
List<String> _unresolvedDirectives(ResolvedUnitResult result) {
  const Set<String> codes = <String>{
    'uri_does_not_exist',
    'uri_has_not_been_generated',
  };
  return <String>[
    for (final Diagnostic diagnostic in result.diagnostics)
      if (codes.contains(diagnostic.diagnosticCode.lowerCaseName))
        '${result.path}:'
            '${result.lineInfo.getLocation(diagnostic.offset).lineNumber}: '
            "cannot resolve '${_unquoted(result.content.substring(diagnostic.offset, diagnostic.offset + diagnostic.length))}'",
  ];
}

/// [literal] without its quotes.
String _unquoted(String literal) =>
    literal.length >= 2 ? literal.substring(1, literal.length - 1) : literal;

/// Whether [element] is declared in a library of `package:web`.
bool _isWeb(Element? element) =>
    element?.library?.uri.toString().startsWith('package:web/') ?? false;

/// Whether [element] is declared in the library [uri].
bool _isIn(Element? element, String uri) =>
    element?.library?.uri.toString() == uri;

/// The nearest interface or extension type that declares [element].
InterfaceElement? _owner(Element? element) {
  Element? at = element is InterfaceElement ? element : element?.enclosingElement;
  while (at != null && at is! InterfaceElement) {
    at = at.enclosingElement;
  }
  return at as InterfaceElement?;
}

/// The name [element] is declared with.
String _declared(Element element) => element.displayName;

/// Collects the lines of the calls in one resolved unit.
class _Finder extends RecursiveAstVisitor<void> {
  /// Creates a finder of [unit] that adds its call lines to [calls] and its fact
  /// lines to [facts].
  _Finder(this.calls, this.facts, ResolvedUnitResult unit)
      : _own = _packageName(unit.libraryElement.uri),
        _from = _pathOf(unit.libraryElement.uri, _packageName(unit.libraryElement.uri) ?? '');

  /// The distinct lines found so far.
  final Set<String> calls;

  /// The distinct fact lines found so far: native calls by file, uses across files.
  final Set<String> facts;

  final String? _own;

  /// The path of the unit's library, the file its calls are made in.
  final String? _from;

  /// Records a reference to [element] from this unit when it is declared in another
  /// library of the package, with the guard it sits under.
  void _use(AstNode node, Element? element) {
    final String? from = _from;
    final String? own = _own;
    final Uri? target = element?.library?.uri;
    if (from == null || own == null || target == null) {
      return;
    }
    final String? to = _pathOf(target, own);
    if (to != null && to != from) {
      facts.add('use\t$from\t$to\t${_guardOf(node)}');
    }
  }

  /// A doc comment's reference names a declaration, and runs nothing: it is not a use.
  @override
  void visitCommentReference(CommentReference node) {}

  @override
  void visitNamedType(NamedType node) {
    final Element? element = node.element;
    if (element is InterfaceElement && _isWeb(element)) {
      calls.add('web type ${_declared(element)}');
    }
    super.visitNamedType(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final Element? element = node.element;
    _use(node, element);
    if (_isWeb(element)) {
      if (element is InterfaceElement) {
        calls.add('web type ${_declared(element)}');
      } else if (element is ExecutableElement &&
          element is! ConstructorElement &&
          element is! SetterElement) {
        _member(element);
      } else if (element is FieldElement) {
        _member(element);
      }
    }
    super.visitSimpleIdentifier(node);
  }

  void _member(Element element) {
    final InterfaceElement? owner = _owner(element);
    if (owner == null) {
      return;
    }
    final bool isStatic = switch (element) {
      ExecutableElement(:final bool isStatic) => isStatic,
      FieldElement(:final bool isStatic) => isStatic,
      _ => false,
    };
    final String kind = isStatic ? 'static' : 'member';
    calls.add('web $kind ${_declared(owner)}.${_declared(element)}');
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    final Element? element = node.writeElement;
    if (_isWeb(element) && element is! ConstructorElement) {
      final InterfaceElement? owner = _owner(element);
      if (owner != null) {
        calls.add('web setter ${_declared(owner)}.${_declared(element!)}');
      }
    }
    super.visitAssignmentExpression(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final ConstructorElement? constructor = node.constructorName.element;
    if (_isWeb(constructor)) {
      final InterfaceElement? owner = _owner(constructor);
      if (owner != null) {
        calls.add('web construct ${_declared(owner)}');
        final String via = _via(node);
        for (final Argument argument in node.argumentList.arguments) {
          if (argument is NamedArgument) {
            final FormalParameterElement? parameter =
                argument.correspondingParameter;
            final String? name = parameter?.name;
            if (name != null) {
              calls.add('web argument ${_declared(owner)}.$name $via');
            }
          }
        }
      }
    }
    super.visitInstanceCreationExpression(node);
  }

  /// `<Owner>.<method>` when [node] is an argument of a call of a web method,
  /// else `-`.
  String _via(InstanceCreationExpression node) {
    final AstNode? list = node.parent;
    final AstNode? call = list is ArgumentList ? list.parent : null;
    if (call is MethodInvocation) {
      final Element? element = call.methodName.element;
      final InterfaceElement? owner = _owner(element);
      if (_isWeb(element) && owner != null) {
        return '${_declared(owner)}.${_declared(element!)}';
      }
    }
    return '-';
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final Element? element = node.methodName.element;
    if (_isIn(element, 'dart:js_interop_unsafe')) {
      calls.add('web name ${_text(node.argumentList)}');
    } else if (_isIn(element, 'dart:ffi') &&
        (element!.displayName == 'lookup' ||
            element.displayName == 'lookupFunction')) {
      final String symbol = _text(node.argumentList);
      calls.add('native symbol $symbol');
      if (_from != null) {
        facts.add('native-at\t$symbol\t$_from');
      }
    }
    super.visitMethodInvocation(node);
  }

  /// The first argument of [list] when it is a string literal or such a
  /// literal's `.toJS`, else `?`.
  String _text(ArgumentList list) {
    if (list.arguments.isEmpty) {
      return '?';
    }
    Expression first = list.arguments.first.argumentExpression;
    if (first is PropertyAccess &&
        first.propertyName.name == 'toJS' &&
        first.target != null) {
      first = first.target!;
    }
    if (first is StringLiteral) {
      return first.stringValue ?? '?';
    }
    return '?';
  }
}
